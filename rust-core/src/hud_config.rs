//! Apple Metal Performance HUD (`MTL_HUD_*`) environment builder, validator,
//! and game classification heuristics.
//!
//! Reference: Apple Developer Documentation — "Customizing the Metal Performance HUD".

use std::collections::BTreeMap;

/// All 19 official Apple Metal Performance HUD metric elements (`MTL_HUD_ELEMENTS`).
pub const VALID_HUD_ELEMENTS: &[&str] = &[
    "device",
    "layersize",
    "layerscale",
    "memory",
    "thermal",
    "fps",
    "fpsgraph",
    "framenumber",
    "gputime",
    "presentdelay",
    "frameinterval",
    "frameintervalgraph",
    "frameintervalhistogram",
    "metalcpu",
    "shaders",
    "disk",
    "gputimeline",
    "toplabeledcommandbuffers",
    "toplabeledencoders",
];

/// All 9 valid `MTL_HUD_ALIGNMENT` values (no hyphens!).
pub const VALID_ALIGNMENTS: &[&str] = &[
    "topleft",
    "topcenter",
    "topright",
    "centerleft",
    "centered",
    "centerright",
    "bottomleft",
    "bottomcenter",
    "bottomright",
];

/// Structured configuration for Apple's native Metal Performance HUD.
#[derive(Debug, Clone, PartialEq)]
pub struct HudConfig {
    pub enabled: bool,
    pub opacity: f64,
    pub scale: f64,
    pub alignment: String,
    pub position_x: Option<u32>,
    pub position_y: Option<u32>,
    pub elements: Vec<String>,
    pub encoder_timing: bool,
    pub gpu_timeline_frames: u32,
    pub gpu_timeline_swap_delta: f64,
    pub show_zero_metrics: bool,
    pub show_metrics_range: bool,
    pub insights_enabled: bool,
    pub insight_timeout: f64,
    pub insight_report_interval: f64,
    pub rusage_update_interval: f64,
    pub metric_timeout: f64,
}

impl Default for HudConfig {
    fn default() -> Self {
        Self {
            enabled: true,
            opacity: 0.92,
            scale: 0.25,
            alignment: "topright".to_string(),
            position_x: None,
            position_y: None,
            elements: vec![
                "fps".to_string(),
                "frameinterval".to_string(),
                "gputime".to_string(),
                "thermal".to_string(),
                "memory".to_string(),
            ],
            encoder_timing: false,
            gpu_timeline_frames: 6,
            gpu_timeline_swap_delta: 1.0,
            show_zero_metrics: false,
            show_metrics_range: false,
            insights_enabled: false,
            insight_timeout: 10.0,
            insight_report_interval: 5.0,
            rusage_update_interval: 3.0,
            metric_timeout: 5.0,
        }
    }
}

impl HudConfig {
    /// Preset tuned for 120Hz ProMotion gaming on iPhone 17 Pro (compact, minimal occlusion).
    pub fn gaming_minimal() -> Self {
        Self {
            scale: 0.20,
            opacity: 0.88,
            alignment: "topright".to_string(),
            elements: vec![
                "fps".to_string(),
                "frameinterval".to_string(),
                "gputime".to_string(),
            ],
            ..Self::default()
        }
    }

    /// Preset tuned for A19 Pro benchmark & thermal throttling tests.
    pub fn promotion_benchmark() -> Self {
        Self {
            scale: 0.28,
            opacity: 0.92,
            alignment: "topleft".to_string(),
            show_metrics_range: true,
            elements: vec![
                "device".to_string(),
                "layersize".to_string(),
                "fps".to_string(),
                "fpsgraph".to_string(),
                "frameinterval".to_string(),
                "frameintervalgraph".to_string(),
                "gputime".to_string(),
                "thermal".to_string(),
                "memory".to_string(),
            ],
            ..Self::default()
        }
    }

    /// Build the exact `MTL_HUD_*` environment variables dictionary for process launch.
    /// Only emits non-default or explicitly configured overrides so Metal uses clean defaults.
    pub fn to_env_map(&self) -> BTreeMap<String, String> {
        let mut env = BTreeMap::new();
        if !self.enabled {
            return env;
        }

        env.insert("MTL_HUD_ENABLED".to_string(), "1".to_string());

        let opacity = self.opacity.clamp(0.0, 1.0);
        if (opacity - 1.0).abs() > 0.005 {
            env.insert("MTL_HUD_OPACITY".to_string(), format!("{opacity:.2}"));
        }

        let scale = self.scale.clamp(0.10, 1.0);
        if (scale - 0.20).abs() > 0.005 {
            env.insert("MTL_HUD_SCALE".to_string(), format!("{scale:.2}"));
        }

        if let (Some(x), Some(y)) = (self.position_x, self.position_y) {
            env.insert("MTL_HUD_POSITION_X".to_string(), x.to_string());
            env.insert("MTL_HUD_POSITION_Y".to_string(), y.to_string());
        } else {
            let align = normalize_alignment(&self.alignment);
            if align != "topright" {
                env.insert("MTL_HUD_ALIGNMENT".to_string(), align.to_string());
            }
        }

        let filtered_elements: Vec<&str> = self
            .elements
            .iter()
            .map(|e| e.trim())
            .filter(|e| VALID_HUD_ELEMENTS.contains(e))
            .collect();
        if !filtered_elements.is_empty() {
            env.insert("MTL_HUD_ELEMENTS".to_string(), filtered_elements.join(","));
        }

        let needs_encoder_timing = self.encoder_timing
            || filtered_elements
                .iter()
                .any(|e| *e == "gputimeline" || *e == "toplabeledencoders");
        if needs_encoder_timing {
            env.insert(
                "MTL_HUD_ENCODER_TIMING_ENABLED".to_string(),
                "1".to_string(),
            );
            let frames = self.gpu_timeline_frames.clamp(1, 10);
            if frames != 6 {
                env.insert(
                    "MTL_HUD_ENCODER_GPU_TIMELINE_FRAME_COUNT".to_string(),
                    frames.to_string(),
                );
            }
            let swap_delta = self.gpu_timeline_swap_delta.clamp(0.1, 10.0);
            if (swap_delta - 1.0).abs() > 0.01 {
                env.insert(
                    "MTL_HUD_ENCODER_GPU_TIMELINE_SWAP_DELTA".to_string(),
                    format!("{swap_delta:.1}"),
                );
            }
        }

        if self.show_zero_metrics {
            env.insert("MTL_HUD_SHOW_ZERO_METRICS".to_string(), "1".to_string());
        }
        if self.show_metrics_range {
            env.insert("MTL_HUD_SHOW_METRICS_RANGE".to_string(), "1".to_string());
        }
        if self.insights_enabled {
            env.insert("MTL_HUD_INSIGHTS_ENABLED".to_string(), "1".to_string());
            let timeout = self.insight_timeout.max(1.0);
            if (timeout - 10.0).abs() > 0.05 {
                env.insert(
                    "MTL_HUD_INSIGHT_TIMEOUT".to_string(),
                    format!("{timeout:.1}"),
                );
            }
            let interval = self.insight_report_interval.max(1.0);
            if (interval - 5.0).abs() > 0.05 {
                env.insert(
                    "MTL_HUD_INSIGHT_REPORT_INTERVAL".to_string(),
                    format!("{interval:.1}"),
                );
            }
        }

        let rusage = self.rusage_update_interval.max(0.1);
        if (rusage - 3.0).abs() > 0.05 {
            env.insert(
                "MTL_HUD_RUSAGE_UPDATE_INTERVAL".to_string(),
                format!("{rusage:.1}"),
            );
        }

        let metric_timeout = self.metric_timeout.max(0.1);
        if (metric_timeout - 5.0).abs() > 0.05 {
            env.insert(
                "MTL_HUD_METRIC_TIMEOUT".to_string(),
                format!("{metric_timeout:.1}"),
            );
        }

        env
    }
}

/// Normalize alignment strings (accepts hyphenated mistakes like `top-right` and fixes them).
pub fn normalize_alignment(raw: &str) -> &'static str {
    let compact = raw.trim().to_ascii_lowercase().replace(['-', '_', ' '], "");
    for &valid in VALID_ALIGNMENTS {
        if compact == valid {
            return valid;
        }
    }
    match compact.as_str() {
        "tl" => "topleft",
        "tc" => "topcenter",
        "tr" => "topright",
        "cl" => "centerleft",
        "c" | "center" => "centered",
        "cr" => "centerright",
        "bl" => "bottomleft",
        "bc" => "bottomcenter",
        "br" => "bottomright",
        _ => "topright",
    }
}

/// Known major iOS game publisher bundle prefixes & keywords for smart "Games Only" filtering.
const GAME_BUNDLE_PREFIXES: &[&str] = &[
    "com.tencent.",
    "com.mihoyo.",
    "com.hoyoverse.",
    "com.kurogame.",
    "com.activision.",
    "com.garena.",
    "com.supercell.",
    "com.epicgames.",
    "com.riotgames.",
    "com.mojang.",
    "com.roblox.",
    "com.ea.",
    "com.gameloft.",
    "com.rockstargames.",
    "com.ubisoft.",
    "com.capcom.",
    "com.sega.",
    "com.bandainamcoent.",
    "com.konami.",
    "com.square-enix.",
    "com.netease.",
    "com.proximabeta.",
    "com.pubg.",
    "com.krafton.",
    "com.valvesoftware.",
    "com.feralinteractive.",
    "com.2kgames.",
    "com.blizzard.",
    "com.nianticlabs.",
    "com.playrix.",
    "com.king.",
    "com.zynga.",
    "com.miniclip.",
    "com.kiloo.",
    "com.innersloth.",
    "com.devolverdigital.",
    "com.kojimaproductions.",
];

const GAME_NAME_KEYWORDS: &[&str] = &[
    "pubg",
    "call of duty",
    "warzone",
    "genshin",
    "honkai",
    "zenless",
    "wuthering",
    "fortnite",
    "minecraft",
    "roblox",
    "fifa",
    "fc mobile",
    "efootball",
    "asphalt",
    "resident evil",
    "assassin",
    "death stranding",
    "valorant",
    "wild rift",
    "brawl stars",
    "clash",
    "free fire",
    "mobile legends",
    "arena breakout",
    "delta force",
    "carx",
    "grid",
    "diablo",
    "league",
    "ark",
];

/// Heuristic to determine if an installed bundle is likely a game.
pub fn is_likely_game(bundle_id: &str, display_name: &str) -> bool {
    let bid = bundle_id.to_ascii_lowercase();
    if bid.starts_with("com.apple.") {
        return false;
    }
    if GAME_BUNDLE_PREFIXES.iter().any(|p| bid.starts_with(p)) {
        return true;
    }
    let name = display_name.to_ascii_lowercase();
    GAME_NAME_KEYWORDS
        .iter()
        .any(|kw| name.contains(kw) || bid.contains(kw))
}

/// Filter out non-launchable iOS system daemons, app extensions, and widgets.
pub fn is_launchable_app(bundle_id: &str, bundle_path: Option<&str>) -> bool {
    let bid = bundle_id.trim();
    if bid.is_empty() {
        return false;
    }
    if let Some(path) = bundle_path {
        if path.ends_with(".appex") || path.contains("/PlugIns/") {
            return false;
        }
    }
    let lower = bid.to_ascii_lowercase();
    for suffix in [
        ".widget",
        ".widgets",
        ".extension",
        ".shareextension",
        ".notificationservice",
        ".notificationcontent",
        ".intentsextension",
        ".broadcastupload",
        ".packet-tunnel",
        ".tunnel",
    ] {
        if lower.ends_with(suffix) {
            return false;
        }
    }
    true
}

/// Validate candidate gateway IPs, filtering out self/loopback addresses that cause EPERM on iOS 27.
pub fn parse_candidate_gateways(csv: &str) -> Vec<String> {
    let mut out = Vec::new();
    for raw in csv.split(',') {
        let ip = raw.trim();
        if ip.is_empty() {
            continue;
        }
        // On iOS 27, dialing 127.0.0.1 or the utun's own interface address (e.g. 10.7.1.1) returns EPERM.
        // LocalDevVPN / WireGuard loopback peer is 10.7.0.1 by default.
        if ip == "127.0.0.1" || ip == "::1" || ip == "localhost" {
            continue;
        }
        if !out.iter().any(|existing: &String| existing == ip) {
            out.push(ip.to_string());
        }
    }
    if out.is_empty() {
        out.push("10.7.0.1".to_string());
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn disabled_hud_emits_empty_env() {
        let cfg = HudConfig {
            enabled: false,
            ..HudConfig::default()
        };
        assert!(cfg.to_env_map().is_empty());
    }

    #[test]
    fn gaming_minimal_emits_valid_apple_env() {
        let env = HudConfig::gaming_minimal().to_env_map();
        assert_eq!(env.get("MTL_HUD_ENABLED").map(String::as_str), Some("1"));
        assert_eq!(
            env.get("MTL_HUD_ELEMENTS").map(String::as_str),
            Some("fps,frameinterval,gputime")
        );
        assert_eq!(env.get("MTL_HUD_OPACITY").map(String::as_str), Some("0.88"));
        // Default alignment (topright) and default scale (0.20) are omitted
        assert!(!env.contains_key("MTL_HUD_ALIGNMENT"));
        assert!(!env.contains_key("MTL_HUD_SCALE"));
    }

    #[test]
    fn alignment_normalization_fixes_hyphens_and_shorthand() {
        assert_eq!(normalize_alignment("top-left"), "topleft");
        assert_eq!(normalize_alignment("BOTTOM_RIGHT"), "bottomright");
        assert_eq!(normalize_alignment("tr"), "topright");
        assert_eq!(normalize_alignment("center"), "centered");
        assert_eq!(normalize_alignment("unknown"), "topright");
    }

    #[test]
    fn explicit_coordinates_override_alignment() {
        let cfg = HudConfig {
            alignment: "bottomleft".to_string(),
            position_x: Some(48),
            position_y: Some(120),
            ..HudConfig::default()
        };
        let env = cfg.to_env_map();
        assert!(!env.contains_key("MTL_HUD_ALIGNMENT"));
        assert_eq!(env.get("MTL_HUD_POSITION_X").map(String::as_str), Some("48"));
        assert_eq!(env.get("MTL_HUD_POSITION_Y").map(String::as_str), Some("120"));
    }

    #[test]
    fn gputimeline_auto_enables_encoder_timing() {
        let cfg = HudConfig {
            elements: vec!["fps".into(), "gputimeline".into()],
            encoder_timing: false,
            gpu_timeline_frames: 8,
            ..HudConfig::default()
        };
        let env = cfg.to_env_map();
        assert_eq!(
            env.get("MTL_HUD_ENCODER_TIMING_ENABLED").map(String::as_str),
            Some("1")
        );
        assert_eq!(
            env.get("MTL_HUD_ENCODER_GPU_TIMELINE_FRAME_COUNT")
                .map(String::as_str),
            Some("8")
        );
    }

    #[test]
    fn rejects_invalid_hud_elements() {
        let cfg = HudConfig {
            elements: vec!["fps".into(), "not_real_metric".into(), "thermal".into()],
            ..HudConfig::default()
        };
        let env = cfg.to_env_map();
        assert_eq!(
            env.get("MTL_HUD_ELEMENTS").map(String::as_str),
            Some("fps,thermal")
        );
    }

    #[test]
    fn game_heuristics_and_extension_filtering() {
        assert!(is_likely_game("com.tencent.ig", "PUBG MOBILE"));
        assert!(is_likely_game("com.miHoYo.GenshinImpact", "Genshin Impact"));
        assert!(is_likely_game("com.kurogame.wutheringwaves.global", "Wuthering Waves"));
        assert!(!is_likely_game("com.apple.Preferences", "Settings"));
        assert!(!is_launchable_app("com.foo.app.widget", None));
        assert!(!is_launchable_app(
            "com.foo.app",
            Some("/var/containers/Bundle/Application/123/App.app/PlugIns/Ext.appex")
        ));
        assert!(is_launchable_app(
            "com.tencent.ig",
            Some("/var/containers/Bundle/Application/123/ShadowTrackerExtra.app")
        ));
    }

    #[test]
    fn gateway_parser_strips_loopback_and_defaults() {
        assert_eq!(
            parse_candidate_gateways("127.0.0.1, 10.7.0.1, 10.7.0.1"),
            vec!["10.7.0.1".to_string()]
        );
        assert_eq!(parse_candidate_gateways("127.0.0.1"), vec!["10.7.0.1".to_string()]);
    }
}
