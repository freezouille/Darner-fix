//! A `sample` with an implicit level in a compute program takes its
//! derivatives from the neighbouring lanes of its quad and samples with
//! `sampleGrad` (`DARNER_SAMPLE_GRAD=1`, off by default); a pixel shader's
//! sample keeps the host's own derivatives, and a group whose lanes cannot be
//! read keeps level 0. Ported from readmet3xt-lab/foxhound PR #591
//! (1596f522e5, GPL-3.0), with the switch given per test thread
//! (`TEST_SAMPLE_GRAD`) instead of read from the environment.

use super::lower::{TEST_HOST_WAVE, TEST_SAMPLE_GRAD};
use crate::native::{
    ComputeIo, HwStage, NativeProgram, ResourceType, RootParam, RootType, StageIo, UsedResource,
};

/// The program's function declarations, by name (the module's intrinsics).
fn functions(l: &super::lower::Lowered) -> Vec<&str> {
    l.functions.iter().map(String::as_str).collect()
}

fn declares(l: &super::lower::Lowered, name: &str) -> bool {
    functions(l).contains(&name)
}

/// `translate` with a test's choice for the switch, for this thread only.
fn with_sample_grad<T>(on: bool, translate: impl FnOnce() -> T) -> T {
    let was = TEST_SAMPLE_GRAD.replace(Some(on));
    let r = translate();
    TEST_SAMPLE_GRAD.set(was);
    r
}

fn table(slot: u8, user_data: u8) -> RootParam {
    RootParam {
        root: RootType::Table,
        table_offset_dwords: 0,
        sgprs: 1,
        base_register: 0,
        user_data,
        slot,
    }
}

fn range(kind: ResourceType, at: u32, dwords: u8, slot: u8, user_data: u8) -> UsedResource {
    UsedResource {
        kind,
        root: RootType::Table,
        table_offset_dwords: at,
        lower_bound: 0,
        stride: 0,
        dwords,
        user_data,
        slot,
    }
}

/// Lowers `native` and validates what it emitted where `dxil.dll` is there.
fn lowered(native: &NativeProgram) -> super::lower::Lowered {
    let p = crate::ir::build(&native.patched_code(), native.wave64, native.vgprs).unwrap();
    let st = crate::structure::structure(&p).unwrap();
    let res = crate::resource::track(&p, &native.layout, native.stage, Some(&st)).unwrap();
    let io = crate::io::raise(&p, native).unwrap();
    let l = super::lower::lower(&super::lower::Parts {
        native,
        p: &p,
        st: &st,
        io: &io,
        res: &res,
        inputs: Vec::new(),
        outputs: Vec::new(),
        prims: Vec::new(),
        mesh_stride: 0,
    })
    .expect("translates");
    validate(&l);
    l
}

/// Lowers `native` with the switch on.
fn lowered_on(native: &NativeProgram) -> super::lower::Lowered {
    with_sample_grad(true, || lowered(native))
}

/// `dxil.dll`, where there is one, checks the form against the stage; without
/// one, the check is skipped and says so.
fn validate(l: &super::lower::Lowered) {
    if let Ok(mut v) =
        super::validator::Validator::load(super::validator::Validator::default_path().as_deref())
    {
        v.validate(&mut l.dxil.clone()).expect("DXIL validation failed");
    } else {
        eprintln!("no dxil.dll; the validator check is skipped");
    }
}

/// `mimg` (the first word of an image instruction reading v0 on: dmask xyzw,
/// v[10:13], the view at s[16:23] and the sampler at s[24:27]) over a group of
/// `threads` threads, the address VGPRs set to `addr` first, its first channel
/// stored to a raw UAV. The view comes from the table at user data 0 and the
/// sampler from the one at user data 2.
fn compute_image(threads: [u32; 3], mimg: u32, addr: &[u32]) -> NativeProgram {
    let mut words = vec![
        0xBE81_0380, // s_mov_b32 s1, 0
        0xBE83_0380, // s_mov_b32 s3, 0
        0xF40C_0400,
        0xFA00_0000, // s_load_dwordx8 s[16:23], s[0:1], 0: the SRV
        0xF408_0300,
        0xFA00_0020, // s_load_dwordx4 s[12:15], s[0:1], 32: the output UAV
        0xF408_0601,
        0xFA00_0000, // s_load_dwordx4 s[24:27], s[2:3], 0: the sampler
        0x7E1E_0280, // v15 = 0: output byte offsets
    ];
    for (reg, &value) in addr.iter().enumerate() {
        // v_mov_b32 v<reg>, literal
        words.extend([0x7E00_02FF | ((reg as u32) << 17), value]);
    }
    words.extend([mimg, 0x00C4_0A00]);
    // buffer_store_dword v10, v15, s[12:15], 0 offen
    words.extend([0xE070_1000, 0x8003_0A0F]);
    words.push(0xBF81_0000); // s_endpgm
    NativeProgram {
        stage: HwStage::Cs,
        wave64: false,
        vgprs: 16,
        layout: vec![table(0, 0), table(1, 2)],
        used: vec![
            range(ResourceType::Srv, 0, 8, 0, 0),
            range(ResourceType::Uav, 8, 4, 0, 0),
            range(ResourceType::Sampler, 0, 4, 1, 2),
        ],
        io: StageIo::Cs(ComputeIo {
            rsrc2: 3 << 1,
            threads,
        }),
        code: words.into_iter().flat_map(u32::to_le_bytes).collect(),
    }
}

/// `image_sample`, 2D, of the first word of `compute_image`.
const SAMPLE_2D: u32 = 0xF080_0F08;

/// A 2D `image_sample` with an implicit level at (0.5, 0.5) over a group of
/// `threads` threads.
fn compute_sample(threads: [u32; 3]) -> NativeProgram {
    compute_image(threads, SAMPLE_2D, &[0.5f32.to_bits(); 2])
}

/// A console wave64 `image_sample` of 64 threads whose coordinates are the
/// thread ids, so the lowering relabels them; a `ds_swizzle_b32` makes the
/// program need the console's lanes (on a 32-lane host it runs as two waves
/// of 32), and the sampled result goes to a raw UAV.
fn wave64_sample() -> NativeProgram {
    let mut words = vec![
        0xBE81_0380, // s_mov_b32 s1, 0
        0xBE83_0380, // s_mov_b32 s3, 0
        0xF40C_0400,
        0xFA00_0000, // s_load_dwordx8 s[16:23], s[0:1], 0: the 2D SRV
        0xF408_0300,
        0xFA00_0020, // s_load_dwordx4 s[12:15], s[0:1], 32: the output UAV
        0xF408_0601,
        0xFA00_0000, // s_load_dwordx4 s[24:27], s[2:3], 0: the sampler
        0x7E1E_0280, // v15 = 0: output byte offsets
        // ds_swizzle_b32 v3, v0 (offset 0): a read of another lane, within 32
    ];
    words.extend([0xD800_0000 | 0x35 << 18, 3 << 24]);
    // image_sample, 2D, dmask xyzw, v[0:1] (the thread ids) -> v[10:13]
    words.extend([SAMPLE_2D, 0x00C4_0A00]);
    // buffer_store_dword v10, v15, s[12:15], 0 offen
    words.extend([0xE070_1000, 0x8003_0A0F]);
    words.push(0xBF81_0000); // s_endpgm
    let mut native = compute_sample([64, 1, 1]);
    native.wave64 = true;
    native.code = words.into_iter().flat_map(u32::to_le_bytes).collect();
    native
}

/// A 2D `image_sample` of 64 threads inside an `if` whose condition differs
/// per lane (`s3 > v0`), its result stored to a raw UAV.
fn branch_sample() -> NativeProgram {
    let words = [
        0xBE81_0380u32, // s_mov_b32 s1, 0
        0xBE83_0380, // s_mov_b32 s3, 0
        0xF40C_0400,
        0xFA00_0000, // s_load_dwordx8 s[16:23], s[0:1], 0: the 2D SRV
        0xF408_0300,
        0xFA00_0020, // s_load_dwordx4 s[12:15], s[0:1], 32: the output UAV
        0xF408_0601,
        0xFA00_0000, // s_load_dwordx4 s[24:27], s[2:3], 0: the sampler
        0x7E1E_0280, // v15 = 0: output byte offsets
        0x7D88_0003, // v_cmp_gt_u32 vcc, s3, v0: a per-lane condition
        0xBE8A_3C6A, // s_and_saveexec_b32 s10, vcc_lo (clear of both descriptors)
        0xBF88_0004, // s_cbranch_execz past the sample and its store
        SAMPLE_2D,
        0x00C4_0A00, // image_sample v[10:13], v[0:1], s[16:23], s[24:27]
        0xE070_1000,
        0x8003_0A0F, // buffer_store_dword v10, v15, s[12:15], 0 offen
        0xBEFE_030A, // s_mov_b32 exec_lo, s10
        0xBF81_0000, // s_endpgm
    ];
    let mut native = compute_sample([64, 1, 1]);
    // A root constant at user data 3 (s3).
    native.layout.push(RootParam {
        root: RootType::Constants,
        table_offset_dwords: 0,
        sgprs: 1,
        base_register: 0,
        user_data: 3,
        slot: 2,
    });
    native.io = StageIo::Cs(ComputeIo {
        rsrc2: 4 << 1,
        threads: [64, 1, 1],
    });
    native.code = words.iter().flat_map(|w| w.to_le_bytes()).collect();
    native
}

/// A pixel shader sampling an implicit-level 2D texture and exporting it.
fn pixel_sample() -> NativeProgram {
    let words = [
        0xBE81_0380u32, // s_mov_b32 s1, 0
        0xF40C_0000,
        0xFA00_0000, // s_load_dwordx8 s[0:7], s[0:1], null
        0xBE88_0380, // s8..s11 = 0: the immediate sampler
        0xBE89_0380,
        0xBE8A_0380,
        0xBE8B_0380,
        0x7E00_02F0, // v_mov_b32 v0, 0.5 (u)
        0x7E02_02F0, // v_mov_b32 v1, 0.5 (v)
        0xBF8C_0070, // s_waitcnt vmcnt(0) lgkmcnt(0)
        0xF080_0108,
        0x0040_0A01, // image_sample v10, v[1:2], s[0:7], s[8:11]
        0xBF8C_3F70, // s_waitcnt vmcnt(0)
        0xF800_180F,
        0x0A0A_0A0A, // exp mrt0 v10, v10, v10, v10 done vm
        0xBF81_0000,
    ];
    NativeProgram {
        stage: HwStage::Ps,
        wave64: false,
        vgprs: 11,
        layout: vec![table(0, 0)],
        used: vec![range(ResourceType::Srv, 0, 8, 0, 0)],
        io: StageIo::Ps {
            inputs: vec![],
            input_addr: 0,
            db_shader_control: 0,
            patches: vec![],
        },
        code: words.iter().flat_map(|w| w.to_le_bytes()).collect(),
    }
}

/// Asserts that `l` sampled at level 0, as before the switch: no gradients,
/// no lane reads.
fn assert_level_zero(l: &super::lower::Lowered, what: &str) {
    assert!(declares(l, "dx.op.sampleLevel.f32"), "{what}: {:?}", functions(l));
    assert!(!declares(l, "dx.op.sampleGrad.f32"), "{what}: {:?}", functions(l));
    assert!(!declares(l, "dx.op.quadOp.f32"), "{what}: {:?}", functions(l));
    assert!(l.quad_reads.is_empty(), "{what}: {:?}", l.quad_reads);
}

/// Asserts that `l` took the grad form, its gradients from `reads`: the kind
/// of each across read, x for every coordinate and then y.
fn assert_grad_form(l: &super::lower::Lowered, reads: &[u8], what: &str) {
    assert!(declares(l, "dx.op.sampleGrad.f32"), "{what}: {:?}", functions(l));
    assert!(declares(l, "dx.op.quadOp.f32"), "{what}: {:?}", functions(l));
    assert!(!declares(l, "dx.op.sampleLevel.f32"), "{what}: {:?}", functions(l));
    assert!(l.wave_ops, "{what}: the lane reads are wave operations");
    assert_eq!(l.quad_reads, reads, "{what}: across x for each coordinate, then across y");
}

/// The quad operations a compute sample's derivatives are read with, and the
/// sample itself, take the place of the level-0 sample; the card makes a
/// pipeline of it too (skipped without a device, as in the cube tests: the
/// in-game refusal would be the pipeline, not DXIL).
#[test]
fn a_compute_sample_reads_its_gradients_from_the_lanes_across() {
    let l = lowered_on(&compute_sample([64, 1, 1]));
    assert_grad_form(&l, &[0, 0, 1, 1], "64 threads");
    if let Ok(host) = super::host::Host::new(false) {
        let (mut shader, _) =
            with_sample_grad(true, || super::intersect_tests::build_compute_shader(&compute_sample([64, 1, 1])))
                .expect("translates");
        shader.static_samplers = shader
            .samplers
            .iter()
            .map(|&w| super::StaticSampler::from_words(w))
            .collect();
        host.compute_pipeline(&shader)
            .expect("the card takes the sampleGrad program");
    } else {
        eprintln!("no device; the pipeline check is skipped");
    }
}

/// Four threads are one quad: the smallest group that still has whole quads
/// takes the grad form.
#[test]
fn four_threads_are_one_quad_and_take_the_grad_form() {
    let l = lowered_on(&compute_sample([4, 1, 1]));
    assert_grad_form(&l, &[0, 0, 1, 1], "[4, 1, 1]");
}

/// A `[2, 2, 1]` group is one 2x2 quad: the case a size check that rounded up
/// to eight, or compared with `>=` instead of `% 4`, would wrongly drop.
#[test]
fn a_two_by_two_group_takes_the_grad_form() {
    let l = lowered_on(&compute_sample([2, 2, 1]));
    assert_grad_form(&l, &[0, 0, 1, 1], "[2, 2, 1]");
}

/// A wave64 group of 64 threads on a host of 32-lane waves relabels the lanes
/// (`thread_id`) and still takes the grad form. The kinds the test records do
/// not say which lanes a read pairs: that a pair stays inside a host wave is
/// the relabelling's work (each host wave a 32-aligned run of console lanes),
/// and `wave_size` shows the 32-lane wave it runs as.
#[test]
fn a_wave64_group_of_64_takes_the_grad_form_from_its_quads() {
    let was = TEST_HOST_WAVE.replace(Some(32));
    let l = lowered_on(&wave64_sample());
    TEST_HOST_WAVE.set(was);
    assert_eq!(l.wave_size, Some(32));
    assert_grad_form(&l, &[0, 0, 1, 1], "wave64 on 32 lanes");
}

/// The offsets (`image_sample_o`), the least level (`image_sample_cl`) and a
/// cube's three direction components all go to `sampleGrad` as the level-0
/// sample had them, and the validator takes each form.
#[test]
fn offsets_the_clamp_and_cubes_take_the_grad_form() {
    let half = 0.5f32.to_bits();
    for (what, mimg, addr, reads) in [
        // image_sample_o (0x30): the offset word (x 2, y 1), then u and v.
        ("image_sample_o", 0xF000_0F08 | 0x30 << 18, vec![0x0102, half, half], vec![0, 0, 1, 1]),
        // image_sample_cl (0x21): u and v, then the least level.
        ("image_sample_cl", 0xF000_0F08 | 0x21 << 18, vec![half, half, 1.0f32.to_bits()], vec![0, 0, 1, 1]),
        // image_sample, cube (dim 3): the middle of the +X face.
        ("a cube", 0xF080_0F18, vec![1.5f32.to_bits(), 1.5f32.to_bits(), 0], vec![0, 0, 0, 1, 1, 1]),
    ] {
        let l = lowered_on(&compute_image([64, 1, 1], mimg, &addr));
        assert_grad_form(&l, &reads, what);
    }
}

/// A sample inside a per-lane branch: the lanes across need not run it, so
/// level 0 stays.
#[test]
fn a_sample_in_a_per_lane_branch_keeps_the_level_zero_sample() {
    let l = lowered_on(&branch_sample());
    assert_level_zero(&l, "a per-lane branch");
}

/// The switch off (the default here) keeps the level-0 sample the translation
/// had.
#[test]
fn the_switch_off_keeps_the_level_zero_sample() {
    let l = with_sample_grad(false, || lowered(&compute_sample([64, 1, 1])));
    assert_level_zero(&l, "switch off");
}

/// A group without whole quads has no neighbours to read: level 0 stays. Six
/// threads leave a half-filled tail quad, whose lanes 6 and 7 are no threads
/// of the group.
#[test]
fn a_group_without_a_quad_keeps_the_level_zero_sample() {
    for threads in [[1, 1, 1], [6, 1, 1], [3, 2, 1]] {
        let l = lowered_on(&compute_sample(threads));
        assert_level_zero(&l, &format!("{threads:?}"));
    }
}

/// A pixel shader's sample keeps the host's own derivatives.
#[test]
fn a_pixel_shaders_sample_is_unchanged() {
    let native = pixel_sample();
    let p = crate::ir::build(&native.patched_code(), native.wave64, native.vgprs).unwrap();
    let st = crate::structure::structure(&p).unwrap();
    let res = crate::resource::track(&p, &native.layout, native.stage, Some(&st)).unwrap();
    let io = crate::io::raise(&p, &native).unwrap();
    let target = super::container::SigElement {
        name: "SV_Target".into(),
        index: 0,
        kind: 16,
        comp: 9,
        interp: 0,
        row: Some(0),
        col: 0,
        cols: 4,
        usage: 15,
        half: false,
    };
    let l = with_sample_grad(true, || {
        super::lower::lower(&super::lower::Parts {
            native: &native,
            p: &p,
            st: &st,
            io: &io,
            res: &res,
            inputs: Vec::new(),
            outputs: vec![target],
            prims: Vec::new(),
            mesh_stride: 0,
        })
    })
    .expect("translates");
    validate(&l);
    assert!(declares(&l, "dx.op.sample.f32"), "{:?}", functions(&l));
    assert!(!declares(&l, "dx.op.sampleGrad.f32"), "{:?}", functions(&l));
    assert!(!declares(&l, "dx.op.sampleLevel.f32"), "{:?}", functions(&l));
    assert!(!declares(&l, "dx.op.quadOp.f32"), "{:?}", functions(&l));
    assert!(l.quad_reads.is_empty(), "{:?}", l.quad_reads);
}
