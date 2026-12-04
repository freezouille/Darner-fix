//! `darner rig`: the PC as the game sees it (card, video memory budget, RTX generation, GPU
//! scheduling, memory, monitor), the tier and F1 preset picked from it and why
//! (`darner_gpu::rig`).
//!
//! Auto-detect only sets the base: `--write` puts its picks into `darner-settings.txt` once
//! ([`base_once`]: the rows the player has not set, and only while the file has no
//! `DARNER_MENU_AUTO` mark), and from then on every row is the player's; nothing re-applies it
//! at a start. `--apply` runs auto-detect again ([`detect_again`]): every pick replaces what
//! the file has, and each change is shown (old -> new, and whether the old value was the
//! player's). The mark keeps what auto-detect last wrote, so a launcher can show which rows are
//! still auto and which the player changed (`darner_gpu::rig::origin`). Everything goes through
//! the F1 menu's own merge and nothing else is written; without this command nothing changes.
//! `--keys` says the same as `name=value` lines ([`keys`]), for `scripts\launcher.ps1`.

use std::path::{Path, PathBuf};

use anyhow::{Context, Result};
use darner_hle::rig::{self, Change, Fill, Hardware, Origin, Recommendation};
use darner_hle::settings;

/// What a write did.
pub(crate) struct Written {
    pub(crate) file: PathBuf,
    /// The picks left as the player had them.
    pub(crate) kept: Vec<&'static str>,
    /// The rows whose value changed, old -> new.
    pub(crate) changes: Vec<Change>,
}

/// Writes `rec` into the settings file in `home` ([`rig::apply`]: the rows the player has not
/// saved, or all of them, with the mark of what was written). A new file gets this build's
/// settings version, so the next start does not ask its one-time question about it.
pub(crate) fn write(home: &Path, rec: &Recommendation, fill: Fill) -> Result<Written> {
    let file = settings::file_in(home);
    let done = rig::apply(&file, rec, fill, &[crate::play::settings_version()])
        .with_context(|| format!("writing {}", file.display()))?;
    Ok(Written {
        file,
        kept: done.kept,
        changes: done.changes,
    })
}

/// The first auto-detect for the Darner folder `home`: its picks for the rows the player has not
/// set. `None`, and nothing written, when auto-detect wrote there before: the rows are the
/// player's then ([`detect_again`] is the way to replace them).
pub(crate) fn base_once(home: &Path, rec: &Recommendation) -> Result<Option<Written>> {
    let file = settings::file_in(home);
    let lines = settings::read(&file).with_context(|| format!("reading {}", file.display()))?;
    if rig::auto_mark(&lines).is_some() {
        return Ok(None);
    }
    write(home, rec, Fill::Unset).map(Some)
}

/// "Run auto-detect again": every pick replaces the file's value, the player's included.
pub(crate) fn detect_again(home: &Path, rec: &Recommendation) -> Result<Written> {
    write(home, rec, Fill::All)
}

fn mb(mb: u64) -> String {
    format!("{:.1} GB", mb as f64 / 1024.0)
}

/// The PC, in lines.
fn describe(hw: &Hardware) -> Vec<String> {
    let mut out = Vec::new();
    match &hw.gpu {
        Some(g) => {
            out.push(format!(
                "card        {} ({}, vendor {:#06x})",
                g.name,
                g.vendor(),
                g.vendor_id
            ));
            let rtx = match g.rtx() {
                Some((series, true)) => format!("RTX {series} series (workstation)"),
                Some((series, false)) => format!("RTX {series} series"),
                None => "no RTX: no DLSS".to_owned(),
            };
            let laptop = if g.laptop() { ", laptop" } else { "" };
            out.push(format!("            {rtx}{laptop}"));
            let budget = g.budget_mb.map_or_else(|| "not given".to_owned(), mb);
            out.push(format!(
                "video mem   {} own, budget {budget}",
                mb(g.dedicated_mb)
            ));
        }
        None => out.push("card        none found".to_owned()),
    }
    out.push(format!(
        "resize BAR  {}: {}",
        format!("{:?}", hw.rebar).to_lowercase(),
        hw.rebar_why
    ));
    let (heaps, why) = rig::upload_heaps(hw.windows_build, hw.rebar);
    out.push(format!(
        "GPU upload  {}: {why}",
        match heaps {
            rig::UploadHeaps::Yes => "the game can use GPU upload heaps",
            rig::UploadHeaps::No => "the game cannot use GPU upload heaps",
            rig::UploadHeaps::Unknown => "GPU upload heaps not known",
        }
    ));
    let hags = match hw.hags {
        Some(true) => "on",
        Some(false) => "off",
        None => "unknown",
    };
    out.push(format!("GPU sched.  {hags}"));
    out.push(format!(
        "memory      {} RAM, commit {} of {} free",
        mb(hw.ram_mb),
        mb(hw.commit_free_mb),
        mb(hw.commit_limit_mb)
    ));
    match hw.monitor {
        Some(m) => out.push(format!(
            "monitor     {}x{} at {} Hz",
            m.width, m.height, m.refresh_hz
        )),
        None => out.push("monitor     unknown".to_owned()),
    }
    out
}

fn origin_word(origin: Origin) -> &'static str {
    match origin {
        Origin::Unset => "not set",
        Origin::Auto => "auto",
        Origin::Player => "yours",
    }
}

/// One line for a launcher: `name=value`, with the line breaks a value might hold made spaces
/// (every line is one fact, the first `=` ends the name).
fn key_line(name: &str, value: impl std::fmt::Display) -> String {
    format!("{name}={}", value.to_string().replace(['\r', '\n'], " "))
}

/// `darner rig --keys`: the PC, the picks and why as `name=value` lines, for a launcher to read
/// instead of the text above (`scripts\launcher.ps1`). Names only ever gain new ones; a value
/// not known is empty. `lines` is the settings file now, for each pick's origin.
pub(crate) fn keys(
    hw: &Hardware,
    rec: &Recommendation,
    per_start: &[(&'static str, String, String)],
    lines: &[(String, String)],
) -> Vec<String> {
    let on_off = |v: Option<bool>| match v {
        Some(true) => "on",
        Some(false) => "off",
        None => "",
    };
    let flag = |v: bool| if v { "1" } else { "0" };
    let mut out = Vec::new();
    match &hw.gpu {
        Some(g) => {
            out.push(key_line("gpu.name", &g.name));
            out.push(key_line("gpu.vendor", g.vendor()));
            out.push(key_line("gpu.vendor_id", format_args!("{:#06x}", g.vendor_id)));
            out.push(key_line("gpu.dedicated_mb", g.dedicated_mb));
            out.push(key_line(
                "gpu.budget_mb",
                g.budget_mb.map(|b| b.to_string()).unwrap_or_default(),
            ));
            let rtx = g.rtx();
            out.push(key_line(
                "gpu.rtx",
                rtx.map(|(s, _)| s.to_string()).unwrap_or_default(),
            ));
            out.push(key_line("gpu.workstation", flag(rtx.is_some_and(|(_, w)| w))));
            out.push(key_line("gpu.laptop", flag(g.laptop())));
        }
        None => out.push(key_line("gpu.name", "")),
    }
    out.push(key_line("rebar", format!("{:?}", hw.rebar).to_lowercase()));
    out.push(key_line("rebar.why", &hw.rebar_why));
    let (heaps, _) = rig::upload_heaps(hw.windows_build, hw.rebar);
    out.push(key_line(
        "upload_heaps",
        match heaps {
            rig::UploadHeaps::Yes => "yes",
            rig::UploadHeaps::No => "no",
            rig::UploadHeaps::Unknown => "",
        },
    ));
    out.push(key_line("hags", on_off(hw.hags)));
    out.push(key_line(
        "windows.build",
        hw.windows_build.map(|b| b.to_string()).unwrap_or_default(),
    ));
    out.push(key_line("ram_mb", hw.ram_mb));
    out.push(key_line("commit.limit_mb", hw.commit_limit_mb));
    out.push(key_line("commit.free_mb", hw.commit_free_mb));
    if let Some(m) = hw.monitor {
        out.push(key_line("monitor.width", m.width));
        out.push(key_line("monitor.height", m.height));
        out.push(key_line("monitor.refresh_hz", m.refresh_hz));
    }
    out.push(key_line("tier", rec.tier.number()));
    out.push(key_line("tier.budget", rec.budget_tier.number()));
    out.push(key_line("tier.range", rec.tier.range()));
    out.push(key_line("tier.measured", flag(rec.tier.measured())));
    out.push(key_line("tier.basis", rec.tier.basis()));
    out.push(key_line("budget_mb", rec.budget_mb));
    out.push(key_line("budget.known", flag(rec.budget_known)));
    out.push(key_line("base", rec.base));
    out.push(key_line("preset", rec.preset));
    for (key, value) in &rec.settings {
        out.push(key_line(&format!("set.{key}"), value));
        out.push(key_line(
            &format!("origin.{key}"),
            origin_word(rig::origin(key, lines)),
        ));
    }
    for reason in &rec.reasons {
        out.push(key_line("why", reason));
    }
    for note in &rec.notes {
        out.push(key_line("note", note));
    }
    for (key, value, reason) in per_start {
        out.push(key_line(&format!("start.{key}"), value));
        out.push(key_line(&format!("start.why.{key}"), reason));
    }
    out
}
/// What a write did, in lines.
fn report(done: &Written) -> Vec<String> {
    let mut out = vec![format!("{}:", done.file.display())];
    for c in &done.changes {
        let old = c
            .old
            .as_deref()
            .map_or("(not set)".to_owned(), |v| format!("{v:?}"));
        out.push(format!(
            "  {}: {old} ({}) -> {:?}",
            c.key,
            origin_word(c.was),
            c.new
        ));
    }
    if done.changes.is_empty() {
        out.push("  no value changed".to_owned());
    }
    for key in &done.kept {
        out.push(format!("  {key}: yours, kept"));
    }
    out
}

/// `darner rig [--home DIR] [--write] [--apply] [--keys]`.
pub(crate) fn run(home: Option<PathBuf>, write_it: bool, apply: bool, keys_only: bool) -> Result<()> {
    let hw = rig::detect();
    let rec = rig::recommend(&hw);
    if keys_only {
        return run_keys(home, write_it, apply, &hw, &rec);
    }
    for line in describe(&hw) {
        println!("{line}");
    }
    println!();
    println!(
        "tier {} (the budget alone: tier {}), preset {} (from {}): {}",
        rec.tier.number(),
        rec.budget_tier.number(),
        rec.preset.to_uppercase(),
        rec.base.to_uppercase(),
        rec.tier.basis()
    );
    let home = match home {
        Some(home) => home,
        None => crate::play::home()?,
    };
    let lines = settings::read(&settings::file_in(&home)).unwrap_or_default();
    let rows = settings::rows();
    for (key, value) in &rec.settings {
        let (label, shown) = rows
            .iter()
            .find(|r| r.key == *key)
            .map_or(("", *value), |r| (r.name(), r.label_of(value)));
        let now = match settings::saved(&lines, key) {
            Some(v) => format!("now {v:?}, {}", origin_word(rig::origin(key, &lines))),
            None => "now not set".to_owned(),
        };
        println!("  {key}={value}    ({label} {shown}; {now})");
    }
    println!("why:");
    for reason in &rec.reasons {
        println!("  {reason}");
    }
    for note in &rec.notes {
        println!("  note: {note}");
    }
    // What `darner play` adds at every start (never saved; `DARNER_AUTO_SWITCHES=0` turns it off).
    let frame_gen = settings::saved(&lines, "DARNER_MENU_FRAMEGEN")
        .or(rec.get("DARNER_MENU_FRAMEGEN"))
        .and_then(|v| v.parse::<u32>().ok())
        .map_or(0, |n| if n == 1 { 2 } else { n });
    println!("per start (not saved; your own value for any of these wins; DARNER_AUTO_SWITCHES=0 turns them off):");
    let per_start = rig::per_start(&hw, frame_gen);
    for (key, value, reason) in &per_start {
        println!("  {key}={value}    ({reason})");
    }
    if per_start.is_empty() {
        println!("  none for this PC");
    }
    if apply {
        let done = detect_again(&home, &rec)?;
        println!();
        for line in report(&done) {
            println!("{line}");
        }
        println!("{}", rig::summary(&rec));
    } else if write_it {
        println!();
        match base_once(&home, &rec)? {
            Some(done) => {
                for line in report(&done) {
                    println!("{line}");
                }
                println!("{}", rig::summary(&rec));
            }
            None => println!(
                "Auto-detect set this folder's base settings before; every row is yours now and was left as it is. --apply runs auto-detect again."
            ),
        }
    } else {
        println!(
            "(nothing written: --write sets these as your base settings once, --apply runs auto-detect again over them)"
        );
    }
    Ok(())
}

/// `--keys`: [`keys`], then with `--apply` or `--write` what was written, also as lines
/// (`written=<file>`, `changed.<KEY>=<new>`, `kept=<KEY>`; `written=` empty when `--write`
/// found the base set before).
fn run_keys(
    home: Option<PathBuf>,
    write_it: bool,
    apply: bool,
    hw: &Hardware,
    rec: &Recommendation,
) -> Result<()> {
    let home = match home {
        Some(home) => home,
        None => crate::play::home()?,
    };
    let lines = settings::read(&settings::file_in(&home)).unwrap_or_default();
    let frame_gen = settings::saved(&lines, "DARNER_MENU_FRAMEGEN")
        .or(rec.get("DARNER_MENU_FRAMEGEN"))
        .and_then(|v| v.parse::<u32>().ok())
        .map_or(0, |n| if n == 1 { 2 } else { n });
    let per_start = rig::per_start(hw, frame_gen);
    for line in keys(hw, rec, &per_start, &lines) {
        println!("{line}");
    }
    let done = if apply {
        Some(detect_again(&home, rec)?)
    } else if write_it {
        base_once(&home, rec)?
    } else {
        return Ok(());
    };
    match done {
        Some(done) => {
            println!("{}", key_line("written", done.file.display()));
            for c in &done.changes {
                println!("{}", key_line(&format!("changed.{}", c.key), c.new));
            }
            for key in &done.kept {
                println!("{}", key_line("kept", key));
            }
        }
        None => println!("written="),
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use darner_hle::rig::{Gpu, Monitor, NVIDIA};

    fn rec(budget_mb: u64) -> Recommendation {
        rig::recommend(&Hardware {
            gpu: Some(Gpu {
                name: "NVIDIA GeForce RTX 2070 SUPER".to_owned(),
                vendor_id: NVIDIA,
                device_id: 0x1E84,
                dedicated_mb: 8192,
                budget_mb: Some(budget_mb),
            }),
            monitor: Some(Monitor {
                width: 2560,
                height: 1440,
                refresh_hz: 144,
            }),
            hags: Some(true),
            ram_mb: 32 * 1024,
            ..Hardware::default()
        })
    }

    #[test]
    fn keys_name_the_pc_the_picks_and_their_origin() {
        let home = tempfile::tempdir().unwrap();
        let file = settings::file_in(home.path());
        let r = rec(7_400);
        base_once(home.path(), &r).unwrap().unwrap();
        settings::write(&file, &[("DARNER_MENU_DLSS", "quality")]).unwrap();
        let lines = settings::read(&file).unwrap();
        let hw = Hardware {
            gpu: Some(Gpu {
                name: "NVIDIA GeForce RTX 2070 SUPER".to_owned(),
                vendor_id: NVIDIA,
                device_id: 0x1E84,
                dedicated_mb: 8192,
                budget_mb: Some(7_400),
            }),
            rebar_why: "a reason\nover two lines".to_owned(),
            ram_mb: 32 * 1024,
            ..Hardware::default()
        };
        let start = [("DARNER_PIPELINE_WORKERS", "4".to_owned(), "why".to_owned())];
        let out = keys(&hw, &r, &start, &lines);
        let has = |l: &str| out.iter().any(|o| o == l);
        assert!(has("gpu.vendor=NVIDIA") && has("gpu.vendor_id=0x10de") && has("gpu.rtx=20"));
        assert!(has("gpu.budget_mb=7400") && has("gpu.laptop=0") && has("hags="));
        assert!(has("rebar.why=a reason over two lines"));
        assert!(has("tier=1") && has("tier.measured=1") && has("base=low"));
        assert!(has("set.DARNER_MENU_DLSS=performance") && has("origin.DARNER_MENU_DLSS=yours"));
        assert!(has("origin.DARNER_MENU_PRESET=auto"));
        assert!(has("start.DARNER_PIPELINE_WORKERS=4") && has("start.why.DARNER_PIPELINE_WORKERS=why"));
        assert!(out.iter().any(|o| o.starts_with("why=7.2 GB video memory budget")));
        assert!(out.iter().all(|o| o.contains('=') && !o.contains('\n')));
    }
    #[test]
    fn a_new_file_gets_the_picks_the_mark_and_the_version() {
        let home = tempfile::tempdir().unwrap();
        let done = base_once(home.path(), &rec(7_400)).unwrap().unwrap();
        assert!(done.kept.is_empty());
        let lines = settings::read(&done.file).unwrap();
        assert_eq!(settings::saved(&lines, settings::PRESET), Some("low"));
        assert_eq!(
            settings::saved(&lines, "DARNER_MENU_DLSS"),
            Some("performance")
        );
        assert_eq!(rig::origin("DARNER_MENU_DLSS", &lines), Origin::Auto);
        assert_eq!(rig::origin("DARNER_PANEL", &lines), Origin::Unset);
        assert_eq!(rig::auto_mark(&lines).unwrap().tier, Some(1));
        let (version, number) = crate::play::settings_version();
        assert_eq!(settings::saved(&lines, version), Some(number));
        // `darner play`'s reading of it: version 2, nothing to ask about.
        let text = std::fs::read_to_string(&done.file).unwrap();
        assert!(crate::play::migrated(&text).is_none());
    }

    #[test]
    fn once_only_then_the_rows_are_the_players() {
        let home = tempfile::tempdir().unwrap();
        let file = settings::file_in(home.path());
        base_once(home.path(), &rec(7_400)).unwrap().unwrap();
        // The player changes a row (F1 saves through the same merge).
        settings::write(&file, &[("DARNER_MENU_DLSS", "quality")]).unwrap();
        let lines = settings::read(&file).unwrap();
        assert_eq!(rig::origin("DARNER_MENU_DLSS", &lines), Origin::Player);
        assert_eq!(rig::origin(settings::PRESET, &lines), Origin::Auto);
        // A later first-start check writes nothing, even for another PC.
        assert!(base_once(home.path(), &rec(15_000)).unwrap().is_none());
        assert_eq!(settings::read(&file).unwrap(), lines);
        // Run again: every pick back, and the change named.
        let done = detect_again(home.path(), &rec(7_400)).unwrap();
        assert_eq!(done.changes.len(), 1);
        let change = &done.changes[0];
        assert_eq!(
            (change.key, change.old.as_deref(), change.was, change.new),
            (
                "DARNER_MENU_DLSS",
                Some("quality"),
                Origin::Player,
                "performance"
            )
        );
        let lines = settings::read(&file).unwrap();
        assert_eq!(rig::origin("DARNER_MENU_DLSS", &lines), Origin::Auto);
    }

    #[test]
    fn the_first_detect_keeps_rows_the_player_set() {
        let home = tempfile::tempdir().unwrap();
        let file = settings::file_in(home.path());
        std::fs::write(
            &file,
            "DARNER_MENU_CONSOLE=series-x\r\nDARNER_MENU_FPS=60\r\nDARNER_SHARPEN=1\r\n",
        )
        .unwrap();
        let done = base_once(home.path(), &rec(7_400)).unwrap().unwrap();
        assert!(
            done.kept.contains(&"DARNER_MENU_CONSOLE") && done.kept.contains(&"DARNER_MENU_FPS")
        );
        let lines = settings::read(&file).unwrap();
        assert_eq!(
            settings::saved(&lines, "DARNER_MENU_CONSOLE"),
            Some("series-x")
        );
        assert_eq!(rig::origin("DARNER_MENU_CONSOLE", &lines), Origin::Player);
        assert_eq!(settings::saved(&lines, "DARNER_MENU_FRAMEGEN"), Some("0"));
        assert_eq!(rig::origin("DARNER_MENU_FRAMEGEN", &lines), Origin::Auto);
        assert_eq!(settings::saved(&lines, settings::PRESET), None);
        // An existing file keeps its own version (or none: the start's question stays its).
        assert_eq!(
            settings::saved(&lines, crate::play::settings_version().0),
            None
        );
        assert_eq!(settings::saved(&lines, "DARNER_SHARPEN"), Some("1"));
    }
}
