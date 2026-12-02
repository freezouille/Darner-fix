//! Per-slot byte bias (`0..=15`) for buffer views that start off a 16-byte
//! boundary.
//!
//! The console can start raw, structured, or typed buffer views on any 4-byte
//! (or 2-byte typed) boundary, while D3D12 raw buffer views must start on a
//! 16-byte boundary. The host shifts the D3D12 raw view down to `start & !15`
//! and publishes `bias = start - (start & !15)` in bits `26..=29` of the slot's
//! `SLOT_STRIDES` / `SLOT_TABLE_STRIDES` dword (`VIEW_START_SHIFT`).
//!
//! Shaders read the slot word (tagged `Tag::TableLoad` so `opt.rs` CSE/LICM
//! deduplicates and hoists it across blocks and loops), extract `bias`, and add
//! it to raw byte offsets (clamped below `0xFFFF_FF00` with `UMin` so negative
//! OOB offsets never wrap around into the leading padding).

use super::super::bitcode::{Attr, Bin, Tag, V};
use super::{Lower, RootType, Source, Why};

impl<'a> Lower<'a> {
    /// Generalized [`Lower::slot_word`] supporting `Loaded`, `Fetched`, `Phi`,
    /// `Select`, `Lanes`, and `LanePhi` heap/table descriptors.
    ///
    /// Tags the `rawBufferLoad.f32` metadata read with [`Tag::TableLoad`] so
    /// `REUSE` and `LICM` deduplicate and hoist it out of loops.
    pub(super) fn slot_word_general(
        &mut self,
        src: &Source,
        allow_table: bool,
    ) -> Result<Option<V>, Why> {
        let mut any_resource_heap = false;
        let leaves = src.leaves();
        if leaves.is_empty() {
            return Ok(None);
        }
        for leaf in leaves {
            let load = match leaf {
                Source::Loaded { load, .. } | Source::Fetched { load, .. } => load,
                _ => return Ok(None),
            };
            match self
                .scalar
                .get(load)
                .and_then(|a| self.x.native.layout.get(a.param))
                .map(|p| p.root)
            {
                Some(RootType::ResourceHeap) => any_resource_heap = true,
                Some(RootType::Table) if allow_table => {}
                _ => return Ok(None),
            }
        }
        let srv_slot = if any_resource_heap {
            super::super::shader::SLOT_STRIDES
        } else {
            super::super::shader::SLOT_TABLE_STRIDES
        };
        if let Source::Loaded { load, first } = src {
            let key = (self.cur, *load, *first);
            if let Some(&v) = self.strides.get(&key) {
                return Ok(Some(v));
            }
        }
        let slot = match src {
            Source::Loaded { load, first } => self.heap_index(*load, *first, false)?,
            Source::Phi { block, args } => self.descriptor_phi(*block, args, false, 16)?,
            Source::Fetched { .. }
            | Source::Lanes { .. }
            | Source::Select { .. }
            | Source::LanePhi { .. } => self.lane_heap_index(src, false)?,
            _ => return Ok(None),
        };
        let c = self.cur;
        // Inside the table whatever the index (lanes that do not run
        // compute one too): a root view has no bounds of its own.
        let last = self.s.m.i32(super::super::shader::SLOT_STRIDES_COUNT - 1);
        let i32t = self.s.t.i32;
        let slot = self.s.op(c, "binary.i32", Attr::ReadNone, i32t, 40, &[slot, last]);
        self.s.m.tag(slot, Tag::Clamp);
        let two = self.s.m.i32(2);
        let byte = self.s.m.bin(c, Bin::Shl, slot, two);
        let h = self.s.root_srv_handle(srv_slot);
        let iu = self.s.m.undef(self.s.t.i32);
        let mask = self.s.m.i8(1);
        let align = self.s.m.i32(4);
        let r = self.s.op(
            c,
            "rawBufferLoad.f32",
            Attr::ReadOnly,
            self.s.t.res_ret,
            139,
            &[h, byte, iu, mask, align],
        );
        self.s.m.tag(r, Tag::TableLoad);
        let f = self.s.m.extract(c, r, 0);
        let v = self.as_int(f);
        if let Source::Loaded { load, first } = src {
            self.strides.insert((c, *load, *first), v);
        }
        Ok(Some(v))
    }

    /// The view-start byte bias (`0..=15`) of `src` from `SLOT_STRIDES` or
    /// `SLOT_TABLE_STRIDES`, or `None` when `DARNER_VIEW_START=0` or `src` is
    /// not a heap/table descriptor.
    pub(super) fn view_start_bias(&mut self, src: &Source) -> Result<Option<V>, Why> {
        if !super::super::shader::view_start() {
            return Ok(None);
        }
        let Some(word) = self.slot_word(src, true)? else {
            return Ok(None);
        };
        let c = self.cur;
        let shift = self.s.m.i32(super::super::shader::VIEW_START_SHIFT);
        let shifted = self.s.m.bin(c, Bin::LShr, word, shift);
        let mask = self.s.m.i32(super::super::shader::VIEW_START_MASK);
        Ok(Some(self.s.m.bin(c, Bin::And, shifted, mask)))
    }

    /// Adds the per-slot view-start byte bias (`0..=15`) to `byte` without
    /// wrapping negative OOB offsets (`>= 0xFFFF_FF00`) into the leading
    /// padding, and without emitting any `select` instructions.
    pub(super) fn add_view_start(&mut self, src: &Source, byte: V) -> Result<V, Why> {
        let Some(bias) = self.view_start_bias(src)? else {
            return Ok(byte);
        };
        let c = self.cur;
        // Clamp above 4 GiB - 256 so negative offsets (e.g. -4 = 0xFFFF_FFFC)
        // stay OOB even after adding `bias <= 15` and multi-dword `+ 4 * k`
        // (up to +60 for x16 scalar loads), instead of wrapping to 0..15.
        let i32t = self.s.t.i32;
        let limit = self.s.m.i32(0xFFFF_FF00);
        let safe = self.s.op(c, "binary.i32", Attr::ReadNone, i32t, 40, &[byte, limit]);
        Ok(self.s.m.bin(c, Bin::Add, safe, bias))
    }
}
