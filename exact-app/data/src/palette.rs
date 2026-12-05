//! Dynamic KeyTao App palette and unified Mobile Keyboard skin extraction.
//!
//! Mirrors KeyTao's `AppPalette.fromSkin(...)` contract: every theme in `keytao-theme`
//! drives (1) the App chrome palette with WCAG contrast guarantees, (2) the desktop
//! candidate panel preview, and (3) the mobile keyboard preview in visual harmony.

use crate::shapes::{
    AppPaletteModel, KeyboardKeyCell, KeyboardPreviewModel, KeyboardRowCells, ThemeEditorModel,
};
use keytao_theme::{
    mobile_layout::{MobileKey, MobileLayout},
    ResolvedImeTheme, RgbaColor,
};
use serde_json::{Map as JsonMap, Value as Json};

#[derive(Clone, Copy, Debug)]
struct Rgb {
    r: f64,
    g: f64,
    b: f64,
}

impl Rgb {
    const fn from_u8(r: u8, g: u8, b: u8) -> Self {
        Self {
            r: r as f64,
            g: g as f64,
            b: b as f64,
        }
    }

    fn from_rgba(c: RgbaColor, under: Rgb) -> Self {
        let a = (c.alpha as f64 / 255.0).clamp(0.0, 1.0);
        Self {
            r: c.red as f64 * a + under.r * (1.0 - a),
            g: c.green as f64 * a + under.g * (1.0 - a),
            b: c.blue as f64 * a + under.b * (1.0 - a),
        }
    }

    fn lerp(self, other: Rgb, t: f64) -> Self {
        let t = t.clamp(0.0, 1.0);
        Self {
            r: self.r + (other.r - self.r) * t,
            g: self.g + (other.g - self.g) * t,
            b: self.b + (other.b - self.b) * t,
        }
    }

    fn luminance(self) -> f64 {
        fn lin(ch: f64) -> f64 {
            let s = (ch / 255.0).clamp(0.0, 1.0);
            if s <= 0.03928 {
                s / 12.92
            } else {
                ((s + 0.055) / 1.055).powf(2.4)
            }
        }
        0.2126 * lin(self.r) + 0.7152 * lin(self.g) + 0.0722 * lin(self.b)
    }

    fn contrast(self, other: Rgb) -> f64 {
        let l1 = self.luminance();
        let l2 = other.luminance();
        let (hi, lo) = if l1 >= l2 { (l1, l2) } else { (l2, l1) };
        (hi + 0.05) / (lo + 0.05)
    }

    fn ensure_contrast(self, backgrounds: &[Rgb], min_ratio: f64, toward: Rgb) -> Rgb {
        if backgrounds.iter().all(|&bg| self.contrast(bg) >= min_ratio) {
            return self;
        }
        for step in 1..=32 {
            let mixed = self.lerp(toward, step as f64 / 32.0);
            if backgrounds.iter().all(|&bg| mixed.contrast(bg) >= min_ratio) {
                return mixed;
            }
        }
        toward
    }

    fn to_hsl(self) -> (f64, f64, f64) {
        let r = (self.r / 255.0).clamp(0.0, 1.0);
        let g = (self.g / 255.0).clamp(0.0, 1.0);
        let b = (self.b / 255.0).clamp(0.0, 1.0);
        let max = r.max(g).max(b);
        let min = r.min(g).min(b);
        let l = (max + min) * 0.5;
        let d = max - min;
        if d <= 1e-6 {
            return (0.0, 0.0, l);
        }
        let s = if l > 0.5 {
            d / (2.0 - max - min)
        } else {
            d / (max + min)
        };
        let mut h = if (max - r).abs() <= 1e-6 {
            ((g - b) / d) + if g < b { 6.0 } else { 0.0 }
        } else if (max - g).abs() <= 1e-6 {
            ((b - r) / d) + 2.0
        } else {
            ((r - g) / d) + 4.0
        };
        h *= 60.0;
        (h.rem_euclid(360.0), s.clamp(0.0, 1.0), l.clamp(0.0, 1.0))
    }

    fn from_hsl(h: f64, s: f64, l: f64) -> Self {
        let h = h.rem_euclid(360.0) / 360.0;
        let s = s.clamp(0.0, 1.0);
        let l = l.clamp(0.0, 1.0);
        if s <= 1e-6 {
            let v = l * 255.0;
            return Self { r: v, g: v, b: v };
        }
        let q = if l < 0.5 {
            l * (1.0 + s)
        } else {
            l + s - l * s
        };
        let p = 2.0 * l - q;
        fn hue2rgb(p: f64, q: f64, mut t: f64) -> f64 {
            if t < 0.0 {
                t += 1.0;
            }
            if t > 1.0 {
                t -= 1.0;
            }
            if t < 1.0 / 6.0 {
                return p + (q - p) * 6.0 * t;
            }
            if t < 0.5 {
                return q;
            }
            if t < 2.0 / 3.0 {
                return p + (q - p) * (2.0 / 3.0 - t) * 6.0;
            }
            p
        }
        Self {
            r: hue2rgb(p, q, h + 1.0 / 3.0) * 255.0,
            g: hue2rgb(p, q, h) * 255.0,
            b: hue2rgb(p, q, h - 1.0 / 3.0) * 255.0,
        }
    }

    fn to_hex(self) -> String {
        format!(
            "#{:02x}{:02x}{:02x}",
            self.r.round().clamp(0.0, 255.0) as u8,
            self.g.round().clamp(0.0, 255.0) as u8,
            self.b.round().clamp(0.0, 255.0) as u8,
        )
    }

    fn to_rgba_hex(self, alpha: f64) -> String {
        format!(
            "#{:02x}{:02x}{:02x}{:02x}",
            self.r.round().clamp(0.0, 255.0) as u8,
            self.g.round().clamp(0.0, 255.0) as u8,
            self.b.round().clamp(0.0, 255.0) as u8,
            (alpha.clamp(0.0, 1.0) * 255.0).round() as u8,
        )
    }
}

const WHITE: Rgb = Rgb::from_u8(255, 255, 255);
const DARK_INK: Rgb = Rgb::from_u8(15, 23, 42);
const LIGHT_BASE_GROUND: Rgb = Rgb::from_u8(243, 245, 248);
const DARK_BASE_GROUND: Rgb = Rgb::from_u8(14, 17, 23);

fn json_rgba_color(value: Option<&Json>) -> Option<RgbaColor> {
    let obj = value?.as_object()?;
    let red = obj.get("red")?.as_u64()? as u8;
    let green = obj.get("green")?.as_u64()? as u8;
    let blue = obj.get("blue")?.as_u64()? as u8;
    let alpha = obj.get("alpha").and_then(Json::as_u64).unwrap_or(255) as u8;
    Some(RgbaColor {
        red,
        green,
        blue,
        alpha,
    })
}

/// Adjusts an accent color while preserving the theme's hue (or clean neutral grayscale
/// for monochrome themes like E-Ink / Minimal) until it meets `min_ratio` on all backgrounds.
fn tune_accent_for_surfaces(seed: Rgb, backgrounds: &[Rgb], min_ratio: f64, dark: bool) -> Rgb {
    if backgrounds.iter().all(|&bg| seed.contrast(bg) >= min_ratio) {
        return seed;
    }
    let (h, s, l) = seed.to_hsl();
    let is_mono = s < 0.08;
    let target_s = if is_mono {
        s.min(0.06)
    } else if dark {
        s.clamp(0.50, 0.88)
    } else {
        s.clamp(0.45, 0.86)
    };
    let mut best: Option<(f64, Rgb)> = None;
    for step in 0..=160 {
        let cand_l = if dark {
            0.35 + (step as f64 / 160.0) * 0.58 // [0.35, 0.93]
        } else {
            0.55 - (step as f64 / 160.0) * 0.45 // [0.55, 0.10]
        };
        let cand = Rgb::from_hsl(h, target_s, cand_l);
        if backgrounds.iter().all(|&bg| cand.contrast(bg) >= min_ratio) {
            let dist = (cand_l - l).abs();
            if best.is_none_or(|(best_dist, _)| dist < best_dist) {
                best = Some((dist, cand));
            }
        }
    }
    if let Some((_, color)) = best {
        return color;
    }
    let fallback = if dark {
        Rgb::from_u8(226, 232, 240)
    } else {
        Rgb::from_u8(17, 24, 39)
    };
    seed.ensure_contrast(backgrounds, min_ratio, fallback)
}

/// Derives a prominent button fill (`buttonStyle="bordered-prominent"`) that keeps the theme's
/// hue while guaranteeing crisp WCAG AA white text (`>= 4.55:1` vs `#FFFFFF`) AND clear
/// separation (`>= 3.05:1`) against both `ground` and `surface`.
fn tune_prominent_accent(seed: Rgb, ground: Rgb, surface: Rgb, dark: bool) -> Rgb {
    const MIN_WHITE_CONTRAST: f64 = 4.55;
    const MIN_BG_CONTRAST: f64 = 3.05;
    let passes = |c: Rgb| {
        c.contrast(WHITE) >= MIN_WHITE_CONTRAST
            && c.contrast(ground) >= MIN_BG_CONTRAST
            && c.contrast(surface) >= MIN_BG_CONTRAST
    };
    let (h, s, l) = seed.to_hsl();
    let is_mono = s < 0.08;
    if passes(seed) && (is_mono || s >= 0.30) {
        return seed;
    }
    let target_s = if is_mono {
        if dark {
            0.10
        } else {
            0.08
        }
    } else if dark {
        s.clamp(0.48, 0.85)
    } else {
        s.clamp(0.45, 0.85)
    };
    let mut best: Option<(f64, Rgb)> = None;
    for step in 0..=180 {
        let cand_l = 0.08 + (step as f64 / 180.0) * 0.54; // [0.08, 0.62]
        let cand = Rgb::from_hsl(h, target_s, cand_l);
        if passes(cand) {
            // In dark mode prefer slightly higher luminance inside the valid band so the button pops;
            // in light mode stay closest to the theme's original lightness.
            let score = if dark {
                -cand.luminance()
            } else {
                (cand_l - l).abs()
            };
            if best.is_none_or(|(best_score, _)| score < best_score) {
                best = Some((score, cand));
            }
        }
    }
    if let Some((_, color)) = best {
        return color;
    }
    // Fallback neutral slate guaranteed to satisfy both white ink >= 4.55 and dark/light surface >= 3.05.
    if dark {
        Rgb::from_u8(100, 116, 139)
    } else {
        Rgb::from_u8(30, 41, 59)
    }
}

pub(crate) fn palette_from_skin(
    theme: &ResolvedImeTheme,
    dark: bool,
    skin_name: String,
) -> AppPaletteModel {
    let base_ground = if dark {
        DARK_BASE_GROUND
    } else {
        LIGHT_BASE_GROUND
    };

    // Match Flutter `AppPalette.fromSkin`: prefer `ui.accentColor`, then `candidate.selectedLabelColor`
    // (NOT `candidate.selectedBackground`, which is typically a pale wash fill).
    let raw_accent_rgba = theme
        .ui
        .accent_color
        .filter(|c| c.alpha > 0)
        .unwrap_or(theme.candidate.selected_label_color);

    let kb_bg_rgba = json_rgba_color(theme.mobile.pointer("/keyboard/background"))
        .filter(|c| c.alpha >= 48);
    let raw_bg_rgba = theme
        .ui
        .background_color
        .filter(|c| c.alpha >= 32)
        .or(kb_bg_rgba)
        .unwrap_or(theme.panel.background);

    let raw_bg = Rgb::from_rgba(raw_bg_rgba, base_ground);
    let lum = raw_bg.luminance();
    let polarity_matches = if dark { lum <= 0.22 } else { lum >= 0.45 };

    // Clamp chroma on the theme background tint so vivid themes (GameBoy, Neon, Sunset, etc.)
    // keep their signature mood while remaining calm and crisp as App chrome.
    let (bg_h, bg_s, bg_l) = raw_bg.to_hsl();
    let calm_bg = if bg_s < 0.06 {
        raw_bg
    } else if dark {
        Rgb::from_hsl(bg_h, bg_s.min(0.24), bg_l.clamp(0.05, 0.16))
    } else {
        Rgb::from_hsl(bg_h, bg_s.min(0.20), bg_l.clamp(0.88, 0.96))
    };

    let mut ground = if polarity_matches {
        base_ground.lerp(calm_bg, if dark { 0.52 } else { 0.48 })
    } else {
        base_ground.lerp(calm_bg, if dark { 0.14 } else { 0.12 })
    };

    // Keep ground inside a calibrated luminance band so elevated cards & borders stay distinct.
    let (gh, gs, gl) = ground.to_hsl();
    if dark {
        let clamped_l = gl.clamp(0.055, 0.085);
        ground = Rgb::from_hsl(gh, gs.min(0.24), clamped_l);
    } else {
        let clamped_l = gl.clamp(0.935, 0.960);
        ground = Rgb::from_hsl(gh, gs.min(0.18), clamped_l);
    }

    let accent_raw = Rgb::from_rgba(raw_accent_rgba, base_ground);
    let (ah, asat, _) = accent_raw.to_hsl();
    let accent_tint = if asat < 0.08 {
        if dark { WHITE } else { DARK_INK }
    } else {
        Rgb::from_hsl(ah, asat.min(0.55), if dark { 0.55 } else { 0.45 })
    };

    let mut surface = if dark {
        ground.lerp(WHITE, 0.048).lerp(accent_tint, 0.018)
    } else {
        ground.lerp(WHITE, 0.88)
    };
    if dark && surface.luminance() > 0.019 {
        surface = ground.lerp(WHITE, 0.036);
    }
    if !dark && surface.luminance() < ground.luminance() + 0.05 {
        surface = ground.lerp(WHITE, 0.94);
    }

    let surface_alt = if dark {
        surface.lerp(WHITE, 0.045)
    } else {
        ground.lerp(WHITE, 0.48)
    };

    let control_bg = if dark {
        surface.lerp(WHITE, 0.075).lerp(accent_tint, 0.022)
    } else {
        ground.lerp(DARK_INK.lerp(accent_tint, 0.22), 0.075)
    };

    let code_bg = if dark {
        ground.lerp(Rgb::from_u8(0, 0, 0), 0.22)
    } else {
        ground.lerp(DARK_INK, 0.035)
    };

    // Tune `accent` for full WCAG AA (>= 4.55) readability on cards, controls, AND `accentSoft` pills.
    let accent_soft_alpha = if dark { 0.20 } else { 0.12 };
    let mut accent = tune_accent_for_surfaces(
        accent_raw,
        &[ground, surface, surface_alt, control_bg],
        4.6,
        dark,
    );
    for _ in 0..2 {
        let soft_on_surface = surface.lerp(accent, accent_soft_alpha);
        let soft_on_ground = ground.lerp(accent, accent_soft_alpha);
        accent = tune_accent_for_surfaces(
            accent,
            &[
                ground,
                surface,
                surface_alt,
                control_bg,
                soft_on_surface,
                soft_on_ground,
            ],
            4.55,
            dark,
        );
    }
    let accent_soft_on_surface = surface.lerp(accent, accent_soft_alpha);
    let accent_soft_on_ground = ground.lerp(accent, accent_soft_alpha);

    let accent_prominent = tune_prominent_accent(accent_raw, ground, surface, dark);

    let accent_fg = if accent.contrast(WHITE) >= accent.contrast(DARK_INK) {
        WHITE
    } else {
        DARK_INK
    };

    let hairline_toward = if dark { WHITE } else { DARK_INK };
    let hairline = (if dark {
        surface.lerp(WHITE, 0.13).lerp(accent, 0.05)
    } else {
        ground.lerp(DARK_INK, 0.13).lerp(accent, 0.04)
    })
    .ensure_contrast(&[surface], 1.32, hairline_toward);

    let hairline_strong = (if dark {
        surface.lerp(WHITE, 0.22).lerp(accent, 0.08)
    } else {
        ground.lerp(DARK_INK, 0.22).lerp(accent, 0.07)
    })
    .ensure_contrast(&[surface], 1.75, hairline_toward);

    // Semantic status tints blended opaquely over `surface` so contrast is deterministic on every skin.
    let (success_bg_rgb, warning_bg_rgb, danger_bg_rgb) = if dark {
        (
            surface.lerp(Rgb::from_u8(16, 185, 129), 0.16),
            surface.lerp(Rgb::from_u8(245, 158, 11), 0.15),
            surface.lerp(Rgb::from_u8(239, 68, 68), 0.17),
        )
    } else {
        (
            surface.lerp(Rgb::from_u8(22, 163, 74), 0.12),
            surface.lerp(Rgb::from_u8(217, 119, 6), 0.14),
            surface.lerp(Rgb::from_u8(220, 38, 38), 0.11),
        )
    };

    let success_rgb = (if dark {
        Rgb::from_u8(94, 234, 212)
    } else {
        Rgb::from_u8(21, 128, 61)
    })
    .ensure_contrast(
        &[ground, surface, success_bg_rgb],
        4.6,
        if dark { Rgb::from_u8(167, 243, 208) } else { Rgb::from_u8(10, 82, 40) },
    );

    let warning_rgb = (if dark {
        Rgb::from_u8(252, 211, 77)
    } else {
        Rgb::from_u8(161, 72, 7)
    })
    .ensure_contrast(
        &[ground, surface, warning_bg_rgb],
        4.6,
        if dark { Rgb::from_u8(254, 240, 138) } else { Rgb::from_u8(120, 53, 15) },
    );

    let danger_rgb = (if dark {
        Rgb::from_u8(252, 165, 165)
    } else {
        Rgb::from_u8(185, 28, 28)
    })
    .ensure_contrast(
        &[ground, surface, danger_bg_rgb],
        4.6,
        if dark { Rgb::from_u8(254, 202, 202) } else { Rgb::from_u8(127, 29, 29) },
    );

    let danger_prominent_rgb =
        tune_prominent_accent(Rgb::from_u8(220, 38, 38), ground, surface, dark);

    let hero_start = if dark {
        surface.lerp(accent, 0.12)
    } else {
        surface.lerp(accent, 0.07)
    };
    let hero_end = if dark {
        surface.lerp(ground, 0.25)
    } else {
        WHITE.lerp(accent, 0.025)
    };

    let all_text_surfaces = [
        ground,
        surface,
        surface_alt,
        control_bg,
        code_bg,
        hero_start,
        hero_end,
        accent_soft_on_surface,
        accent_soft_on_ground,
        success_bg_rgb,
        warning_bg_rgb,
        danger_bg_rgb,
    ];
    let primary_surfaces = [
        ground,
        surface,
        surface_alt,
        control_bg,
        code_bg,
        hero_start,
        hero_end,
    ];

    let ink_seed = Rgb::from_rgba(theme.candidate.foreground, surface);
    let ink_ok = if dark {
        ink_seed.luminance() > 0.45
    } else {
        ink_seed.luminance() < 0.25
    };
    let ink_fallback = if dark {
        Rgb::from_u8(241, 245, 249)
    } else {
        Rgb::from_u8(17, 24, 39)
    };
    let ink = (if ink_ok { ink_seed } else { ink_fallback }).ensure_contrast(
        &all_text_surfaces,
        7.0,
        if dark { WHITE } else { Rgb::from_u8(10, 15, 28) },
    );

    let muted = ink
        .lerp(surface, if dark { 0.30 } else { 0.36 })
        .ensure_contrast(&primary_surfaces, 5.2, ink);

    let subtle = ink
        .lerp(surface, if dark { 0.40 } else { 0.44 })
        .ensure_contrast(&[ground, surface, surface_alt, control_bg, code_bg], 4.55, ink);

    AppPaletteModel {
        is_dark: dark,
        skin_name,
        ground: ground.to_hex(),
        surface: surface.to_hex(),
        surface_alt: surface_alt.to_hex(),
        control_bg: control_bg.to_hex(),
        hairline: hairline.to_hex(),
        hairline_strong: hairline_strong.to_hex(),
        ink: ink.to_hex(),
        muted: muted.to_hex(),
        subtle: subtle.to_hex(),
        accent: accent.to_hex(),
        accent_prominent: accent_prominent.to_hex(),
        accent_soft: accent.to_rgba_hex(accent_soft_alpha),
        accent_border: accent.to_rgba_hex(if dark { 0.50 } else { 0.38 }),
        accent_fg: accent_fg.to_hex(),
        hero_start: hero_start.to_hex(),
        hero_end: hero_end.to_hex(),
        success: success_rgb.to_hex(),
        success_bg: success_bg_rgb.to_hex(),
        warning: warning_rgb.to_hex(),
        warning_bg: warning_bg_rgb.to_hex(),
        danger: danger_rgb.to_hex(),
        danger_prominent: danger_prominent_rgb.to_hex(),
        danger_bg: danger_bg_rgb.to_hex(),
        code_bg: code_bg.to_hex(),
    }
}

pub(crate) fn keyboard_preview_from_skin(
    theme: &ResolvedImeTheme,
    dark: bool,
    space_label: &str,
    skin_name: &str,
    kb_bg_image_uri: String,
    logo_uri: String,
    layout: &MobileLayout,
) -> KeyboardPreviewModel {
    let kb = theme.mobile.get("keyboard");
    let cbar = theme.mobile.get("candidateBar");
    let key = kb.and_then(|k| k.get("key"));
    let key_types = kb.and_then(|k| k.get("keyTypes"));
    let toolbar = kb.and_then(|k| k.get("toolbar"));

    let fallback_kb_bg = if dark { "#1a1d24ff" } else { "#d5d9e2ff" };
    let fallback_key_bg = if dark { "#2e323dff" } else { "#ffffffff" };
    let fallback_key_fg = if dark { "#f1f5f9ff" } else { "#111827ff" };
    let fallback_action_bg = if dark { "#232732ff" } else { "#bcc3d0ff" };
    let fallback_accent = rgba_hex(
        theme
            .ui
            .accent_color
            .unwrap_or(theme.candidate.selected_background),
    );

    let kb_grad_stops = extract_gradient_stops(kb.and_then(|k| k.get("backgroundGradient")));
    let kb_grad_angle = kb
        .and_then(|k| k.get("backgroundGradientAngle"))
        .and_then(Json::as_f64)
        .unwrap_or(180.0);
    let kb_bg_gradient = format_css_linear_gradient(&kb_grad_stops, kb_grad_angle);
    let kb_bg_gradient_end = kb_grad_stops.last().cloned().unwrap_or_default();

    let kb_bg = kb_grad_stops
        .first()
        .cloned()
        .or_else(|| kb.and_then(|k| json_hex(k.get("background"))))
        .unwrap_or_else(|| rgba_hex(theme.panel.background));
    let kb_bg = if kb_bg.ends_with("00") {
        fallback_kb_bg.to_string()
    } else {
        kb_bg
    };

    let kb_texture = kb
        .and_then(|k| k.get("backgroundTexture"))
        .and_then(Json::as_str)
        .filter(|s| matches!(*s, "grain" | "dots" | "grid" | "scanlines"))
        .unwrap_or("")
        .to_string();
    let kb_texture_color = kb
        .and_then(|k| json_hex(k.get("backgroundTextureColor")))
        .unwrap_or_default();
    let kb_texture_scale = kb
        .and_then(|k| k.get("backgroundTextureScale"))
        .and_then(Json::as_f64)
        .unwrap_or(1.0)
        .clamp(0.5, 2.0);
    let kb_texture_label = texture_display_name(&kb_texture).to_string();

    let kb_border = rgba_hex(theme.panel.border_color);
    let toolbar_bg = toolbar
        .and_then(|t| json_hex(t.get("background")))
        .unwrap_or_else(|| kb_bg.clone());
    let toolbar_fg = toolbar
        .and_then(|t| json_hex(t.get("foreground")))
        .unwrap_or_else(|| rgba_hex(theme.candidate.label_color));
    let toolbar_accent = toolbar
        .and_then(|t| json_hex(t.get("selectedForeground")))
        .unwrap_or_else(|| fallback_accent.clone());

    let cand_bar_bg = cbar
        .and_then(|c| json_hex(c.get("background")))
        .unwrap_or_else(|| toolbar_bg.clone());
    let cand_sel_bg = cbar
        .and_then(|c| json_hex(c.get("selectedBackground")))
        .unwrap_or_else(|| rgba_hex(theme.candidate.selected_background));
    let cand_sel_fg = cbar
        .and_then(|c| json_hex(c.get("selectedForeground")))
        .unwrap_or_else(|| rgba_hex(theme.candidate.selected_foreground));
    let cand_fg = cbar
        .and_then(|c| json_hex(c.get("foreground")))
        .unwrap_or_else(|| rgba_hex(theme.candidate.foreground));

    let char_key = key_types.and_then(|kt| kt.get("character"));
    let func_key = key_types.and_then(|kt| kt.get("function"));
    let enter_key = key_types.and_then(|kt| kt.get("enter"));
    let key_classes = kb.and_then(|k| k.get("keyClasses"));
    let primary_class = key_classes.and_then(|kc| kc.get("primary"));

    let key_bg = char_key
        .and_then(|c| json_hex(c.get("background")))
        .or_else(|| key.and_then(|k| json_hex(k.get("background"))))
        .unwrap_or_else(|| fallback_key_bg.into());
    let key_fg = char_key
        .and_then(|c| json_hex(c.get("foreground")))
        .or_else(|| key.and_then(|k| json_hex(k.get("foreground"))))
        .unwrap_or_else(|| fallback_key_fg.into());
    let key_hint_fg = key
        .and_then(|k| json_hex(k.get("hintForeground")))
        .unwrap_or_else(|| rgba_hex(theme.candidate.comment_color));
    let key_border = char_key
        .and_then(|c| json_hex(c.get("borderColor")))
        .or_else(|| key.and_then(|k| json_hex(k.get("borderColor"))))
        .unwrap_or_else(|| rgba_hex(theme.panel.border_color));
    let key_shadow = key
        .and_then(|k| json_hex(k.get("shadowColor")))
        .unwrap_or_else(|| if dark { "#00000066" } else { "#0f172a28" }.into());
    let key_shadow_blur = key
        .and_then(|k| k.get("shadowBlur"))
        .and_then(Json::as_f64)
        .unwrap_or(1.5)
        .clamp(0.0, 24.0);
    let key_shadow_offset_x = key
        .and_then(|k| k.get("shadowOffsetX"))
        .and_then(Json::as_f64)
        .unwrap_or(0.0)
        .clamp(-4.0, 4.0);
    let key_shadow_offset_y = key
        .and_then(|k| k.get("shadowOffsetY"))
        .and_then(Json::as_f64)
        .unwrap_or(1.0)
        .clamp(-12.0, 16.0);
    let key_radius = key
        .and_then(|k| k.get("cornerRadius"))
        .and_then(Json::as_f64)
        .unwrap_or(7.0)
        .clamp(0.0, 28.0);
    let press_effect_label = extract_press_effect_label(kb, key);
    let press_overlay_label = extract_press_overlay_label(kb, key, key_types);
    let press_neighbors_label = extract_press_neighbors_label(kb, key);

    let action_bg = func_key
        .and_then(|f| json_hex(f.get("background")))
        .unwrap_or_else(|| fallback_action_bg.into());
    let action_fg = func_key
        .and_then(|f| json_hex(f.get("foreground")))
        .unwrap_or_else(|| key_fg.clone());

    let primary_bg = enter_key
        .and_then(|e| json_hex(e.get("background")))
        .or_else(|| primary_class.and_then(|p| json_hex(p.get("background"))))
        .unwrap_or_else(|| rgba_hex(theme.candidate.selected_background));
    let primary_fg = enter_key
        .and_then(|e| json_hex(e.get("foreground")))
        .or_else(|| primary_class.and_then(|p| json_hex(p.get("foreground"))))
        .unwrap_or_else(|| rgba_hex(theme.candidate.selected_foreground));

    let has_highlight_layer = key
        .and_then(|k| json_hex(k.get("highlightColor")))
        .is_some_and(|hex| !hex.ends_with("00"));
    let has_row_or_id_selectors = kb
        .and_then(|k| k.get("keyRows"))
        .and_then(Json::as_object)
        .is_some_and(|m| !m.is_empty())
        || kb
            .and_then(|k| k.get("keyIds"))
            .and_then(Json::as_object)
            .is_some_and(|m| !m.is_empty());

    let resolved_space = if space_label.trim().is_empty() {
        "键道".into()
    } else {
        space_label.to_string()
    };
    let rows = keyboard_rows_from_layout(
        layout,
        &resolved_space,
        kb,
        &fallback_accent,
        dark,
    );
    let hint_align = normalize_hint_align(layout.hint_align.as_deref(), "left");
    let bottom_hint_align = normalize_hint_align(layout.bottom_hint_align.as_deref(), "right");
    let ascii_rows = if layout.ascii_rows.is_empty() {
        default_qwerty_rows(&resolved_space, kb, &toolbar_accent, dark)
    } else {
        keyboard_rows_from_slice(
            &layout.ascii_rows,
            &hint_align,
            &bottom_hint_align,
            &resolved_space,
            kb,
            &toolbar_accent,
            dark,
        )
    };
    let number_rows = keyboard_rows_from_slice(
        &layout.number_rows,
        &hint_align,
        &bottom_hint_align,
        &resolved_space,
        kb,
        &toolbar_accent,
        dark,
    );
    let symbol_rows = keyboard_rows_from_slice(
        &layout.symbol_rows,
        &hint_align,
        &bottom_hint_align,
        &resolved_space,
        kb,
        &toolbar_accent,
        dark,
    );
    let has_key_gradients = rows
        .iter()
        .any(|r| r.keys.iter().any(|k| k.bg_gradient != "none"));

    KeyboardPreviewModel {
        kb_bg,
        kb_bg_gradient,
        kb_bg_gradient_end,
        kb_border,
        kb_bg_image_uri,
        kb_texture,
        kb_texture_color,
        kb_texture_scale,
        kb_texture_label,
        toolbar_bg,
        toolbar_fg,
        toolbar_accent,
        cand_bar_bg,
        cand_sel_bg,
        cand_sel_fg,
        cand_fg,
        key_bg,
        key_fg,
        key_hint_fg,
        key_border,
        key_shadow,
        key_shadow_blur,
        key_shadow_offset_x,
        key_shadow_offset_y,
        key_radius,
        press_effect_label,
        press_overlay_label,
        press_neighbors_label,
        has_highlight_layer,
        has_key_gradients,
        has_row_or_id_selectors,
        action_bg,
        action_fg,
        primary_bg,
        primary_fg,
        space_label: resolved_space,
        skin_name: skin_name.to_string(),
        layout_name: if layout.name.trim().is_empty() {
            layout.id.clone()
        } else {
            layout.name.clone()
        },
        logo_uri,
        hint_align,
        bottom_hint_align,
        rows,
        ascii_rows,
        number_rows,
        symbol_rows,
    }
}

pub(crate) fn normalize_hint_align(raw: Option<&str>, default: &str) -> String {
    match raw.map(str::trim) {
        Some("left") => "left".into(),
        Some("center") => "center".into(),
        Some("right") => "right".into(),
        _ => default.into(),
    }
}

fn format_mobile_command_brief(cmd: Option<&keytao_theme::mobile_layout::MobileCommand>) -> String {
    let Some(cmd) = cmd else {
        return String::new();
    };
    let val = cmd.value.as_deref().unwrap_or("").trim();
    match cmd.command_type.as_str() {
        "input" | "directInput" | "rimeInput" => val.to_string(),
        "backspace" => "⌫".into(),
        "enter" => "⏎".into(),
        "space" => "空格".into(),
        "shift" => "⇧".into(),
        "mode" => format!("层:{val}"),
        "keyboardMode" => "中/英".into(),
        "edit" => format!("编辑:{val}"),
        "panel" => format!("面板:{val}"),
        other if !val.is_empty() => format!("{other}:{val}"),
        other => other.to_string(),
    }
}

pub(crate) fn keyboard_rows_from_slice(
    rows: &[Vec<MobileKey>],
    hint_align: &str,
    bottom_hint_align: &str,
    space_label: &str,
    kb_json: Option<&Json>,
    accent_hex: &str,
    dark: bool,
) -> Vec<KeyboardRowCells> {
    rows.iter()
        .enumerate()
        .map(|(row_idx, row)| {
            let keys = row
                .iter()
                .enumerate()
                .map(|(col_idx, k)| {
                    mobile_key_to_cell(
                        k,
                        row_idx,
                        col_idx,
                        hint_align,
                        bottom_hint_align,
                        space_label,
                        kb_json,
                        accent_hex,
                        dark,
                    )
                })
                .collect();
            KeyboardRowCells {
                index: row_idx as f64,
                keys,
            }
        })
        .collect()
}

pub(crate) fn keyboard_rows_from_layout(
    layout: &MobileLayout,
    space_label: &str,
    kb_json: Option<&Json>,
    accent_hex: &str,
    dark: bool,
) -> Vec<KeyboardRowCells> {
    if layout.rows.is_empty() {
        return default_qwerty_rows(space_label, kb_json, accent_hex, dark);
    }
    let hint_align = normalize_hint_align(layout.hint_align.as_deref(), "left");
    let bottom_hint_align = normalize_hint_align(layout.bottom_hint_align.as_deref(), "right");
    keyboard_rows_from_slice(
        &layout.rows,
        &hint_align,
        &bottom_hint_align,
        space_label,
        kb_json,
        accent_hex,
        dark,
    )
}

fn is_single_alnum_key_id(s: &str) -> bool {
    let bytes = s.as_bytes();
    bytes.len() == 1 && (bytes[0].is_ascii_lowercase() || bytes[0].is_ascii_digit())
}

fn merge_json_object(dst: &mut JsonMap<String, Json>, src: Option<&Json>) {
    if let Some(obj) = src.and_then(Json::as_object) {
        for (k, v) in obj {
            dst.insert(k.clone(), v.clone());
        }
    }
}

fn resolve_key_cell_style(
    kb_json: Option<&Json>,
    row_idx: usize,
    key_id_lower: &str,
    cmd_type: &str,
    _label: &str,
    is_function_type: bool,
    is_accent_class: bool,
    accent_hex: &str,
    dark: bool,
) -> JsonMap<String, Json> {
    let mut style = JsonMap::new();
    let Some(kb) = kb_json else {
        return style;
    };
    let types = kb.get("keyTypes");
    let classes = kb.get("keyClasses");
    let key_rows = kb.get("keyRows");
    let key_ids = kb.get("keyIds");

    // Spec B.7 layering order (low -> high):
    // key -> keyTypes.{function|character} -> keyRows.<row> -> keyTypes.{space|enter|backspace|shift}
    // -> keyClasses.accent -> keyIds.<keyId>
    merge_json_object(&mut style, kb.get("key"));
    merge_json_object(
        &mut style,
        types.and_then(|t| t.get(if is_function_type { "function" } else { "character" })),
    );

    if !is_function_type && cmd_type != "shift" && is_single_alnum_key_id(key_id_lower) {
        let row_key = row_idx.to_string();
        merge_json_object(&mut style, key_rows.and_then(|r| r.get(&row_key)));
    }

    let specific_type = match cmd_type {
        "space" => Some("space"),
        "enter" | "return" => Some("enter"),
        "backspace" => Some("backspace"),
        "shift" => Some("shift"),
        _ => None,
    };
    if let Some(st) = specific_type {
        merge_json_object(&mut style, types.and_then(|t| t.get(st)));
    }

    if is_accent_class {
        merge_json_object(&mut style, classes.and_then(|c| c.get("accent")));
    }

    if is_single_alnum_key_id(key_id_lower) {
        merge_json_object(&mut style, key_ids.and_then(|ids| ids.get(key_id_lower)));
    }

    if !style.contains_key("pressEffectColor") {
        style.insert("pressEffectColor".into(), Json::String(accent_hex.to_string()));
    }
    if !style.contains_key("shadowColor") {
        style.insert(
            "shadowColor".into(),
            Json::String(if dark { "#00000066" } else { "#0f172a28" }.into()),
        );
    }
    style
}

fn build_key_box_shadow(
    style: &JsonMap<String, Json>,
    pressed: bool,
    keep_fill: bool,
    press_effect: &str,
    press_color: &str,
    dark: bool,
) -> String {
    let num = |k: &str, def: f64| style.get(k).and_then(Json::as_f64).unwrap_or(def);
    let mut parts: Vec<String> = Vec::new();

    // Raised highlight layer (Spec B.7: shown when not pressed, or on keep-fill press effects)
    if !pressed || keep_fill {
        if let Some(hi_color) = json_hex(style.get("highlightColor")) {
            if !hi_color.ends_with("00") {
                let hx = num("highlightOffsetX", 0.0).clamp(-4.0, 4.0);
                let hy = num("highlightOffsetY", 0.0).clamp(-4.0, 4.0);
                let hb = num("highlightBlur", 0.0).clamp(0.0, 8.0);
                if hx != 0.0 || hy != 0.0 || hb != 0.0 {
                    parts.push(format!("{hx:.1}px {hy:.1}px {hb:.1}px {hi_color}"));
                }
            }
        }
    }

    // Primary shadow layer (uses pressedShadowColor while pressed)
    let shadow_color = if pressed {
        json_hex(style.get("pressedShadowColor")).or_else(|| json_hex(style.get("shadowColor")))
    } else {
        json_hex(style.get("shadowColor"))
    }
    .unwrap_or_else(|| if dark { "#00000066" } else { "#0f172a28" }.into());

    if !shadow_color.ends_with("00") {
        let sx = num("shadowOffsetX", 0.0).clamp(-4.0, 4.0);
        let sy = num("shadowOffsetY", 1.0).clamp(0.0, 4.0);
        let sb = num("shadowBlur", 0.0).clamp(0.0, 8.0);
        if sx != 0.0 || sy != 0.0 || sb != 0.0 {
            parts.push(format!("{sx:.1}px {sy:.1}px {sb:.1}px {shadow_color}"));
        }
    }

    // Press-effect extra shadow layer (lift elevation or glow aura)
    if pressed {
        match press_effect {
            "lift" => parts.push("0px 4px 8px #00000048".into()),
            "glow" => {
                if !press_color.is_empty() && !press_color.ends_with("00") {
                    parts.push(format!("0px 0px 9px {press_color}"));
                }
            }
            "outline" | "ripple" => {
                if !press_color.is_empty() && !press_color.ends_with("00") {
                    parts.push(format!("0px 0px 0px 1.5px {press_color}"));
                }
            }
            _ => {}
        }
    }

    if parts.is_empty() {
        "none".into()
    } else {
        parts.join(", ")
    }
}

struct KeyCellMeta {
    bottom_hint: String,
    hint_align: String,
    bottom_hint_align: String,
    swipe_up_label: String,
    swipe_down_label: String,
    swipe_left_label: String,
    swipe_right_label: String,
    long_press_label: String,
    alternates_csv: String,
    ascii_label: String,
    ascii_value: String,
    ascii_cmd_type: String,
    ascii_cmd_value: String,
    ascii_long_press_label: String,
    ascii_alternates_csv: String,
    cmd_type: String,
    cmd_value: String,
    style_name: String,
    row_span: f64,
    is_space_or_backspace: bool,
}

impl Default for KeyCellMeta {
    fn default() -> Self {
        Self {
            bottom_hint: String::new(),
            hint_align: "left".into(),
            bottom_hint_align: "right".into(),
            swipe_up_label: String::new(),
            swipe_down_label: String::new(),
            swipe_left_label: String::new(),
            swipe_right_label: String::new(),
            long_press_label: String::new(),
            alternates_csv: String::new(),
            ascii_label: String::new(),
            ascii_value: String::new(),
            ascii_cmd_type: String::new(),
            ascii_cmd_value: String::new(),
            ascii_long_press_label: String::new(),
            ascii_alternates_csv: String::new(),
            cmd_type: "input".into(),
            cmd_value: String::new(),
            style_name: "default".into(),
            row_span: 1.0,
            is_space_or_backspace: false,
        }
    }
}

fn build_key_cell(
    row_idx: usize,
    col_idx: usize,
    label: String,
    sub_label: String,
    action: String,
    width: f64,
    is_action: bool,
    is_primary: bool,
    is_function_type: bool,
    is_accent_class: bool,
    cmd_type: &str,
    key_id_lower: &str,
    meta: KeyCellMeta,
    kb_json: Option<&Json>,
    accent_hex: &str,
    dark: bool,
) -> KeyboardKeyCell {
    let style = resolve_key_cell_style(
        kb_json,
        row_idx,
        key_id_lower,
        cmd_type,
        &label,
        is_function_type,
        is_accent_class,
        accent_hex,
        dark,
    );
    let fallback_bg = if is_primary {
        accent_hex.to_string()
    } else if is_action {
        if dark { "#232732ff" } else { "#bcc3d0ff" }.into()
    } else {
        if dark { "#2e323dff" } else { "#ffffffff" }.into()
    };
    let fallback_fg = if is_primary {
        "#ffffffff".into()
    } else {
        if dark { "#f1f5f9ff" } else { "#111827ff" }.into()
    };

    let bg = json_hex(style.get("background")).unwrap_or(fallback_bg);
    let fg = json_hex(style.get("foreground")).unwrap_or(fallback_fg);
    let hint_fg = json_hex(style.get("hintForeground")).unwrap_or_else(|| fg.clone());
    let pressed_bg = json_hex(style.get("pressedBackground")).unwrap_or_else(|| accent_hex.into());
    let pressed_fg = json_hex(style.get("pressedForeground")).unwrap_or_else(|| fg.clone());
    let border_color = json_hex(style.get("borderColor"))
        .unwrap_or_else(|| if dark { "#ffffff1a" } else { "#0f172a18" }.into());
    let border_width = style
        .get("borderWidth")
        .and_then(Json::as_f64)
        .unwrap_or(0.5)
        .clamp(0.0, 2.5);
    let corner_radius = style
        .get("cornerRadius")
        .and_then(Json::as_f64)
        .unwrap_or(7.0)
        .clamp(0.0, 24.0);

    let stops = extract_gradient_stops(style.get("backgroundGradient"));
    let grad_angle = style
        .get("backgroundGradientAngle")
        .and_then(Json::as_f64)
        .unwrap_or(180.0);
    let bg_gradient = format_css_linear_gradient(&stops, grad_angle);

    let press_effect = style
        .get("pressEffect")
        .and_then(Json::as_str)
        .unwrap_or("sink")
        .to_string();
    let press_overlay = style
        .get("pressOverlay")
        .and_then(Json::as_str)
        .unwrap_or("none")
        .to_string();
    let press_neighbors = style
        .get("pressNeighbors")
        .and_then(Json::as_str)
        .unwrap_or("none")
        .to_string();
    let press_effect_color = json_hex(style.get("pressEffectColor"))
        .unwrap_or_else(|| accent_hex.to_string());
    let keep_fill_on_press = matches!(
        press_effect.as_str(),
        "none" | "lift" | "glow" | "bounce" | "jelly" | "outline" | "labelPop" | "ripple"
    );

    let box_shadow = build_key_box_shadow(&style, false, keep_fill_on_press, &press_effect, &press_effect_color, dark);
    let pressed_box_shadow = build_key_box_shadow(&style, true, keep_fill_on_press, &press_effect, &press_effect_color, dark);

    KeyboardKeyCell {
        row_idx: row_idx as f64,
        col_idx: col_idx as f64,
        label,
        sub_label,
        bottom_hint: meta.bottom_hint,
        hint_align: meta.hint_align,
        bottom_hint_align: meta.bottom_hint_align,
        swipe_up_label: meta.swipe_up_label,
        swipe_down_label: meta.swipe_down_label,
        swipe_left_label: meta.swipe_left_label,
        swipe_right_label: meta.swipe_right_label,
        long_press_label: meta.long_press_label,
        alternates_csv: meta.alternates_csv,
        ascii_label: meta.ascii_label,
        ascii_value: meta.ascii_value,
        ascii_cmd_type: meta.ascii_cmd_type,
        ascii_cmd_value: meta.ascii_cmd_value,
        ascii_long_press_label: meta.ascii_long_press_label,
        ascii_alternates_csv: meta.ascii_alternates_csv,
        cmd_type: meta.cmd_type,
        cmd_value: meta.cmd_value,
        style_name: meta.style_name,
        row_span: meta.row_span,
        is_space_or_backspace: meta.is_space_or_backspace,
        action,
        width,
        is_action,
        is_primary,
        bg,
        bg_gradient,
        fg,
        hint_fg,
        pressed_bg,
        pressed_fg,
        border_color,
        border_width,
        corner_radius,
        box_shadow,
        pressed_box_shadow,
        keep_fill_on_press,
        press_effect,
        press_overlay,
        press_neighbors,
        press_effect_color,
    }
}

fn mobile_key_to_cell(
    key: &MobileKey,
    row_idx: usize,
    col_idx: usize,
    hint_align: &str,
    bottom_hint_align: &str,
    space_label: &str,
    kb_json: Option<&Json>,
    accent_hex: &str,
    dark: bool,
) -> KeyboardKeyCell {
    let style_name = key.style.as_deref().unwrap_or("");
    let cmd = key.action.as_ref().map(|a| a.command_type.as_str()).unwrap_or("");
    let is_primary = style_name == "enter" || cmd == "enter" || cmd == "return";
    let is_space = cmd == "space" || key.value.as_deref() == Some(" ");
    let is_space_or_backspace = is_space || cmd == "backspace" || cmd == "backspaceGesture";
    let is_function_type = matches!(
        cmd,
        "mode" | "keyboardMode" | "space" | "enter" | "return" | "backspace" | "language"
            | "toggle_ascii" | "number" | "numbers" | "symbol" | "symbols" | "layer"
            | "clear" | "dismiss" | "panel"
    ) || style_name == "function";
    let is_action = !is_primary && !is_space && (is_function_type || cmd == "shift");
    let is_accent_class = style_name == "accent";

    let label = if is_space {
        space_label.to_string()
    } else if !key.label.trim().is_empty() {
        key.label.clone()
    } else {
        match cmd {
            "backspace" => "⌫".into(),
            "shift" => "⇧".into(),
            "enter" | "return" => "确认".into(),
            "language" | "mode" | "toggle_ascii" => "中/英".into(),
            "number" | "numbers" => "123".into(),
            "symbol" | "symbols" => "符".into(),
            _ => key.value.clone().unwrap_or_default(),
        }
    };

    let sub_label = key
        .mnemonic
        .as_ref()
        .and_then(|m| {
            m.top
                .as_ref()
                .filter(|s| !s.trim().is_empty())
                .cloned()
        })
        .or_else(|| key.hint.clone().filter(|s| !s.trim().is_empty()))
        .unwrap_or_default();

    let bottom_hint = key
        .bottom_hint
        .clone()
        .filter(|s| !s.trim().is_empty())
        .or_else(|| {
            key.mnemonic
                .as_ref()
                .and_then(|m| m.bottom_lines.iter().find(|s| !s.trim().is_empty()).cloned())
        })
        .unwrap_or_default();

    let action = if cmd == "backspace" {
        "⌫".into()
    } else if is_space {
        "空格".into()
    } else if is_primary {
        "确认".into()
    } else if is_action {
        label.clone()
    } else {
        key.value
            .clone()
            .filter(|v| !v.trim().is_empty())
            .unwrap_or_else(|| label.clone())
    };

    let key_id_lower = key
        .value
        .as_deref()
        .filter(|v| !v.trim().is_empty())
        .unwrap_or(&label)
        .to_ascii_lowercase();

    let width = key.weight.unwrap_or(1.0).clamp(0.5, 6.0) as f64;
    let alternates_csv = key
        .alternates
        .iter()
        .map(|a| {
            let v = a.value.as_deref().unwrap_or(&a.label);
            if v == a.label {
                a.label.clone()
            } else {
                format!("{}:{v}", a.label)
            }
        })
        .collect::<Vec<_>>()
        .join(", ");

    let ascii_alternates_csv = key
        .ascii_alternates
        .iter()
        .map(|a| {
            let v = a.value.as_deref().unwrap_or(&a.label);
            if v == a.label {
                a.label.clone()
            } else {
                format!("{}:{v}", a.label)
            }
        })
        .collect::<Vec<_>>()
        .join(", ");

    let meta = KeyCellMeta {
        bottom_hint,
        hint_align: hint_align.to_string(),
        bottom_hint_align: bottom_hint_align.to_string(),
        swipe_up_label: format_mobile_command_brief(key.swipe_up.as_ref()),
        swipe_down_label: format_mobile_command_brief(key.swipe_down.as_ref()),
        swipe_left_label: if is_space_or_backspace {
            String::new()
        } else {
            format_mobile_command_brief(key.swipe_left.as_ref())
        },
        swipe_right_label: if is_space_or_backspace {
            String::new()
        } else {
            format_mobile_command_brief(key.swipe_right.as_ref())
        },
        long_press_label: format_mobile_command_brief(key.long_press.as_ref()),
        alternates_csv,
        ascii_label: key.ascii_label.clone().unwrap_or_default(),
        ascii_value: key.ascii_value.clone().unwrap_or_default(),
        ascii_cmd_type: key
            .ascii_action
            .as_ref()
            .map(|a| a.command_type.clone())
            .unwrap_or_default(),
        ascii_cmd_value: key
            .ascii_action
            .as_ref()
            .and_then(|a| a.value.clone())
            .unwrap_or_default(),
        ascii_long_press_label: format_mobile_command_brief(key.ascii_long_press.as_ref()),
        ascii_alternates_csv,
        cmd_type: if cmd.is_empty() { "input".into() } else { cmd.to_string() },
        cmd_value: key
            .action
            .as_ref()
            .and_then(|a| a.value.clone())
            .or_else(|| key.value.clone())
            .unwrap_or_default(),
        style_name: if style_name.is_empty() {
            "default".into()
        } else {
            style_name.to_string()
        },
        row_span: key.row_span.unwrap_or(1).clamp(1, 8) as f64,
        is_space_or_backspace,
    };

    build_key_cell(
        row_idx,
        col_idx,
        label,
        sub_label,
        action,
        width,
        is_action,
        is_primary,
        is_function_type,
        is_accent_class,
        cmd,
        &key_id_lower,
        meta,
        kb_json,
        accent_hex,
        dark,
    )
}

pub(crate) fn default_qwerty_rows(
    space_label: &str,
    kb_json: Option<&Json>,
    accent_hex: &str,
    dark: bool,
) -> Vec<KeyboardRowCells> {
    let mk = |row_idx: usize,
              col_idx: usize,
              label: &str,
              action: &str,
              cmd: &str,
              width: f64,
              is_action: bool,
              is_primary: bool,
              is_func: bool| {
        let kid = label.to_ascii_lowercase();
        build_key_cell(
            row_idx,
            col_idx,
            label.into(),
            String::new(),
            action.into(),
            width,
            is_action,
            is_primary,
            is_func,
            false,
            cmd,
            &kid,
            KeyCellMeta {
                cmd_type: cmd.into(),
                cmd_value: kid.clone(),
                is_space_or_backspace: matches!(cmd, "space" | "backspace"),
                ..Default::default()
            },
            kb_json,
            accent_hex,
            dark,
        )
    };
    vec![
        KeyboardRowCells {
            index: 0.0,
            keys: ["Q", "W", "E", "R", "T", "Y", "U", "I", "O", "P"]
                .into_iter()
                .enumerate()
                .map(|(i, k)| mk(0, i, k, k, "input", 1.0, false, false, false))
                .collect(),
        },
        KeyboardRowCells {
            index: 1.0,
            keys: ["A", "S", "D", "F", "G", "H", "J", "K", "L"]
                .into_iter()
                .enumerate()
                .map(|(i, k)| mk(1, i, k, k, "input", 1.0, false, false, false))
                .collect(),
        },
        KeyboardRowCells {
            index: 2.0,
            keys: {
                let mut v = vec![mk(2, 0, "⇧", "⇧", "shift", 1.4, true, false, false)];
                v.extend(
                    ["Z", "X", "C", "V", "B", "N", "M"]
                        .into_iter()
                        .enumerate()
                        .map(|(i, k)| mk(2, i + 1, k, k, "input", 1.0, false, false, false)),
                );
                v.push(mk(2, 8, "⌫", "⌫", "backspace", 1.4, true, false, true));
                v
            },
        },
        KeyboardRowCells {
            index: 3.0,
            keys: vec![
                mk(3, 0, "123", "123", "numbers", 1.5, true, false, true),
                mk(3, 1, "中", "中", "language", 1.2, true, false, true),
                mk(3, 2, space_label, "空格", "space", 4.6, false, false, true),
                mk(3, 3, "确认", "确认", "enter", 2.0, false, true, true),
            ],
        },
    ]
}

pub(crate) fn extract_gradient_stops(val: Option<&Json>) -> Vec<String> {
    let Some(arr) = val.and_then(Json::as_array) else {
        return Vec::new();
    };
    let stops: Vec<String> = arr.iter().filter_map(|v| json_hex(Some(v))).collect();
    if stops.len() >= 2 {
        stops
    } else {
        Vec::new()
    }
}

pub(crate) fn format_css_linear_gradient(stops: &[String], angle: f64) -> String {
    if stops.len() < 2 {
        return "none".into();
    }
    let norm_angle = ((angle % 360.0) + 360.0) % 360.0;
    if stops.len() == 2 {
        format!(
            "linear-gradient({norm_angle:.0}deg, {} 0%, {} 100%)",
            stops[0], stops[1]
        )
    } else {
        format!(
            "linear-gradient({norm_angle:.0}deg, {} 0%, {} 50%, {} 100%)",
            stops[0], stops[1], stops[2]
        )
    }
}

pub(crate) fn texture_display_name(raw: &str) -> &'static str {
    match raw.trim() {
        "grain" => "颗粒",
        "dots" => "点阵",
        "grid" => "方格",
        "scanlines" => "横纹",
        _ => "",
    }
}

pub(crate) fn rgba_hex(c: RgbaColor) -> String {
    format!("#{:02x}{:02x}{:02x}{:02x}", c.red, c.green, c.blue, c.alpha)
}

pub(crate) fn json_hex(val: Option<&Json>) -> Option<String> {
    let v = val?;
    if let Some(s) = v.as_str() {
        let trimmed = s.trim();
        if trimmed.starts_with('#') && (trimmed.len() == 7 || trimmed.len() == 9) {
            return Some(trimmed.to_string());
        }
    }
    if let Some(obj) = v.as_object() {
        let r = obj.get("red")?.as_u64()? as u8;
        let g = obj.get("green")?.as_u64()? as u8;
        let b = obj.get("blue")?.as_u64()? as u8;
        let a = obj.get("alpha").and_then(Json::as_u64).unwrap_or(255) as u8;
        return Some(format!("#{r:02x}{g:02x}{b:02x}{a:02x}"));
    }
    None
}

pub(crate) fn hex_rgb_only(hex: &str) -> String {
    let trimmed = hex.trim();
    if trimmed.starts_with('#') && trimmed.len() >= 7 {
        trimmed[..7].to_uppercase()
    } else {
        String::new()
    }
}

pub(crate) fn press_effect_display_name(raw: &str) -> &'static str {
    match raw.trim() {
        "sink" => "下沉",
        "scale" => "缩放",
        "bounce" => "回弹",
        "jelly" => "果冻",
        "lift" => "上浮",
        "glow" => "光晕",
        "flash" | "einkFlash" => "闪光",
        "ripple" => "涟漪",
        "outline" => "描边",
        "labelPop" => "字符弹出",
        "colorCycle" => "变色",
        "neon" | "neonPulse" => "霓虹脉冲",
        "ink" | "inkSpread" => "墨迹",
        "spark" | "sparkle" => "火花",
        "wave" => "波纹",
        "" | "none" => "",
        _ => "按键特效",
    }
}

pub(crate) fn press_overlay_display_name(raw: &str) -> &'static str {
    match raw.trim() {
        "ring" => "光环",
        "sparkle" => "火花",
        "confetti" => "彩纸",
        "stars" => "星星",
        "bubble" => "气泡",
        "wave" => "波纹",
        "ink" => "墨迹",
        "charFly" => "飞字",
        _ => "",
    }
}

pub(crate) fn press_neighbors_display_name(raw: &str) -> &'static str {
    match raw.trim() {
        "avoid" => "避让",
        "shrink" => "收缩",
        "domino" => "多米诺",
        "shake" => "晃动",
        _ => "",
    }
}

fn extract_press_effect_label(kb: Option<&Json>, key: Option<&Json>) -> String {
    let raw = key
        .and_then(|k| k.get("pressEffect"))
        .or_else(|| kb.and_then(|k| k.get("pressEffect")))
        .and_then(Json::as_str)
        .unwrap_or("");
    if raw == "sink" || raw.is_empty() || raw == "none" {
        String::new()
    } else {
        press_effect_display_name(raw).to_string()
    }
}

fn extract_press_overlay_label(
    kb: Option<&Json>,
    key: Option<&Json>,
    key_types: Option<&Json>,
) -> String {
    let raw = key
        .and_then(|k| k.get("pressOverlay"))
        .or_else(|| kb.and_then(|k| k.get("pressOverlay")))
        .or_else(|| key_types.and_then(|kt| kt.get("enter")).and_then(|e| e.get("pressOverlay")))
        .and_then(Json::as_str)
        .unwrap_or("");
    press_overlay_display_name(raw).to_string()
}

fn extract_press_neighbors_label(kb: Option<&Json>, key: Option<&Json>) -> String {
    let raw = key
        .and_then(|k| k.get("pressNeighbors"))
        .or_else(|| kb.and_then(|k| k.get("pressNeighbors")))
        .and_then(Json::as_str)
        .unwrap_or("");
    press_neighbors_display_name(raw).to_string()
}

pub(crate) fn theme_editor_from_skin(
    theme: &ResolvedImeTheme,
    source_json: Option<&Json>,
    theme_id: String,
    built_in: bool,
    dark: bool,
) -> ThemeEditorModel {
    let target = if dark { "dark" } else { "light" };
    let kb = theme.mobile.get("keyboard");
    let key = kb.and_then(|k| k.get("key"));

    let source_stops = |pointer: &str| -> Vec<String> {
        let Some(src) = source_json else {
            return Vec::new();
        };
        let target_ptr = format!("/{target}{pointer}");
        let val = src.pointer(&target_ptr).or_else(|| src.pointer(pointer));
        extract_gradient_stops(val)
    };

    let kb_stops = {
        let s = source_stops("/mobile/keyboard/backgroundGradient");
        if s.is_empty() {
            extract_gradient_stops(kb.and_then(|k| k.get("backgroundGradient")))
        } else {
            s
        }
    };
    let key_stops = {
        let s = source_stops("/mobile/keyboard/key/backgroundGradient");
        if s.is_empty() {
            extract_gradient_stops(key.and_then(|k| k.get("backgroundGradient")))
        } else {
            s
        }
    };

    let kb_bg = kb
        .and_then(|k| json_hex(k.get("background")))
        .unwrap_or_else(|| rgba_hex(theme.panel.background));
    let key_bg = key
        .and_then(|k| json_hex(k.get("background")))
        .unwrap_or_else(|| if dark { "#2e323dff" } else { "#ffffffff" }.into());

    let kb_texture = kb
        .and_then(|k| k.get("backgroundTexture"))
        .and_then(Json::as_str)
        .filter(|s| matches!(*s, "grain" | "dots" | "grid" | "scanlines"))
        .unwrap_or("none")
        .to_string();

    ThemeEditorModel {
        target: target.into(),
        theme_id,
        built_in,
        kb_background: hex_rgb_only(&kb_bg),
        kb_opacity: (kb
            .and_then(|k| k.get("backgroundOpacity"))
            .and_then(Json::as_f64)
            .unwrap_or(1.0)
            * 100.0)
            .round()
            .clamp(0.0, 100.0),
        kb_has_gradient: kb_stops.len() >= 2,
        kb_grad_stop1: kb_stops.first().map(|s| hex_rgb_only(s)).unwrap_or_else(|| hex_rgb_only(&kb_bg)),
        kb_grad_stop2: kb_stops.get(1).map(|s| hex_rgb_only(s)).unwrap_or_else(|| {
            rgba_hex(
                theme
                    .ui
                    .accent_color
                    .unwrap_or(theme.candidate.selected_background),
            )[..7]
                .to_uppercase()
        }),
        kb_grad_stop3: kb_stops.get(2).map(|s| hex_rgb_only(s)).unwrap_or_default(),
        kb_grad_angle: kb
            .and_then(|k| k.get("backgroundGradientAngle"))
            .and_then(Json::as_f64)
            .unwrap_or(180.0)
            .round()
            .clamp(0.0, 360.0),
        kb_texture,
        kb_texture_color: kb
            .and_then(|k| json_hex(k.get("backgroundTextureColor")))
            .unwrap_or_else(|| if dark { "#FFFFFF1F" } else { "#0000001F" }.into()),
        kb_texture_scale: (kb
            .and_then(|k| k.get("backgroundTextureScale"))
            .and_then(Json::as_f64)
            .unwrap_or(1.0)
            * 100.0)
            .round()
            .clamp(50.0, 200.0),
        key_background: hex_rgb_only(&key_bg),
        key_foreground: key
            .and_then(|k| json_hex(k.get("foreground")))
            .map(|s| hex_rgb_only(&s))
            .unwrap_or_default(),
        key_hint_foreground: key
            .and_then(|k| json_hex(k.get("hintForeground")))
            .map(|s| hex_rgb_only(&s))
            .unwrap_or_default(),
        key_pressed_background: key
            .and_then(|k| json_hex(k.get("pressedBackground")))
            .map(|s| hex_rgb_only(&s))
            .unwrap_or_default(),
        key_border_color: key
            .and_then(|k| json_hex(k.get("borderColor")))
            .unwrap_or_default(),
        key_border_width: key
            .and_then(|k| k.get("borderWidth"))
            .and_then(Json::as_f64)
            .unwrap_or(0.5)
            .clamp(0.0, 2.0),
        key_corner_radius: key
            .and_then(|k| k.get("cornerRadius"))
            .and_then(Json::as_f64)
            .unwrap_or(7.0)
            .round()
            .clamp(0.0, 24.0),
        key_has_gradient: key_stops.len() >= 2,
        key_grad_stop1: key_stops.first().map(|s| hex_rgb_only(s)).unwrap_or_else(|| hex_rgb_only(&key_bg)),
        key_grad_stop2: key_stops.get(1).map(|s| hex_rgb_only(s)).unwrap_or_else(|| hex_rgb_only(&kb_bg)),
        key_grad_stop3: key_stops.get(2).map(|s| hex_rgb_only(s)).unwrap_or_default(),
        key_grad_angle: key
            .and_then(|k| k.get("backgroundGradientAngle"))
            .and_then(Json::as_f64)
            .unwrap_or(180.0)
            .round()
            .clamp(0.0, 360.0),
        key_shadow_color: key
            .and_then(|k| json_hex(k.get("shadowColor")))
            .unwrap_or_else(|| if dark { "#00000066" } else { "#1A222C1C" }.into()),
        key_pressed_shadow_color: key
            .and_then(|k| json_hex(k.get("pressedShadowColor")))
            .unwrap_or_default(),
        key_shadow_offset_x: key
            .and_then(|k| k.get("shadowOffsetX"))
            .and_then(Json::as_f64)
            .unwrap_or(0.0)
            .clamp(-4.0, 4.0),
        key_shadow_offset_y: key
            .and_then(|k| k.get("shadowOffsetY"))
            .and_then(Json::as_f64)
            .unwrap_or(1.5)
            .clamp(0.0, 4.0),
        key_shadow_blur: key
            .and_then(|k| k.get("shadowBlur"))
            .and_then(Json::as_f64)
            .unwrap_or(0.0)
            .clamp(0.0, 8.0),
        key_highlight_color: key
            .and_then(|k| json_hex(k.get("highlightColor")))
            .unwrap_or_default(),
        key_highlight_offset_x: key
            .and_then(|k| k.get("highlightOffsetX"))
            .and_then(Json::as_f64)
            .unwrap_or(0.0)
            .clamp(-4.0, 4.0),
        key_highlight_offset_y: key
            .and_then(|k| k.get("highlightOffsetY"))
            .and_then(Json::as_f64)
            .unwrap_or(0.0)
            .clamp(-4.0, 4.0),
        key_highlight_blur: key
            .and_then(|k| k.get("highlightBlur"))
            .and_then(Json::as_f64)
            .unwrap_or(0.0)
            .clamp(0.0, 8.0),
        press_effect: key
            .and_then(|k| k.get("pressEffect"))
            .and_then(Json::as_str)
            .unwrap_or("sink")
            .to_string(),
        press_overlay: key
            .and_then(|k| k.get("pressOverlay"))
            .and_then(Json::as_str)
            .unwrap_or("none")
            .to_string(),
        press_neighbors: key
            .and_then(|k| k.get("pressNeighbors"))
            .and_then(Json::as_str)
            .unwrap_or("none")
            .to_string(),
        press_duration: key
            .and_then(|k| k.get("pressDuration"))
            .and_then(Json::as_f64)
            .unwrap_or(80.0)
            .round()
            .clamp(0.0, 200.0),
        press_effect_color: key
            .and_then(|k| json_hex(k.get("pressEffectColor")))
            .map(|s| hex_rgb_only(&s))
            .unwrap_or_default(),
        motion_key_press_duration: kb
            .and_then(|k| k.get("motion"))
            .and_then(|m| m.get("keyPressDuration"))
            .and_then(Json::as_f64)
            .unwrap_or(95.0)
            .round()
            .clamp(0.0, 250.0),
        motion_panel_transition_duration: kb
            .and_then(|k| k.get("motion"))
            .and_then(|m| m.get("panelTransitionDuration"))
            .and_then(Json::as_f64)
            .unwrap_or(220.0)
            .round()
            .clamp(0.0, 500.0),
        motion_tab_switch_duration: kb
            .and_then(|k| k.get("motion"))
            .and_then(|m| m.get("tabSwitchDuration"))
            .and_then(Json::as_f64)
            .unwrap_or(180.0)
            .round()
            .clamp(0.0, 400.0),
        motion_popup_enter_duration: kb
            .and_then(|k| k.get("motion"))
            .and_then(|m| m.get("popupEnterDuration"))
            .and_then(Json::as_f64)
            .unwrap_or(140.0)
            .round()
            .clamp(0.0, 350.0),
        mobile_bg_image: kb
            .and_then(|k| k.get("backgroundImage"))
            .and_then(Json::as_str)
            .unwrap_or_default()
            .to_string(),
        font_weight: serde_json::to_value(theme.font.weight)
            .ok()
            .and_then(|v| v.as_str().map(String::from))
            .unwrap_or_else(|| "regular".into()),
        pc_border_color: hex_rgb_only(&rgba_hex(theme.panel.border_color)),
        pc_border_width: theme.panel.border_width as f64,
        pc_padding_x: theme.panel.padding_x as f64,
        pc_padding_y: theme.panel.padding_y as f64,
        pc_gap: theme.panel.gap as f64,
        pc_shadow: theme.panel.shadow,
        pc_comment_position: match theme.candidate.comment_position {
            keytao_theme::CommentPosition::Below => "below",
            keytao_theme::CommentPosition::Inline => "inline",
        }
        .into(),
        pc_separator_visible: theme.candidate.separator_visible,
        pc_separator_color: hex_rgb_only(&rgba_hex(theme.candidate.separator_color)),
        pc_nav_hide_horizontal: theme.navigation.hide_horizontal,
        pc_nav_hide_horizontal_embedded: theme.navigation.hide_horizontal_embedded,
        pc_nav_hide_vertical: theme.navigation.hide_vertical,
        pc_nav_hide_vertical_embedded: theme.navigation.hide_vertical_embedded,
        pc_cand_bg: hex_rgb_only(&rgba_hex(theme.candidate.background)),
        pc_cand_fg: hex_rgb_only(&rgba_hex(theme.candidate.foreground)),
        pc_sel_bg: hex_rgb_only(&rgba_hex(theme.candidate.selected_background)),
        pc_sel_fg: hex_rgb_only(&rgba_hex(theme.candidate.selected_foreground)),
        pc_mode_bg: hex_rgb_only(&rgba_hex(theme.mode_hint.background)),
        pc_mode_fg: hex_rgb_only(&rgba_hex(theme.mode_hint.foreground)),
        key_font_scale: (key
            .and_then(|k| k.get("fontScale"))
            .and_then(Json::as_f64)
            .unwrap_or(1.0)
            * 100.0)
            .round()
            .clamp(60.0, 160.0),
        key_hint_font_scale: (key
            .and_then(|k| k.get("hintFontScale"))
            .and_then(Json::as_f64)
            .unwrap_or(1.0)
            * 100.0)
            .round()
            .clamp(60.0, 160.0),
        mobile_toolbar_bg: kb
            .and_then(|k| k.get("toolbar"))
            .and_then(|t| json_hex(t.get("background")))
            .map(|s| hex_rgb_only(&s))
            .unwrap_or_default(),
        mobile_toolbar_fg: kb
            .and_then(|k| k.get("toolbar"))
            .and_then(|t| json_hex(t.get("foreground")))
            .map(|s| hex_rgb_only(&s))
            .unwrap_or_default(),
        mobile_toolbar_accent: kb
            .and_then(|k| k.get("toolbar"))
            .and_then(|t| json_hex(t.get("accent")))
            .map(|s| hex_rgb_only(&s))
            .unwrap_or_default(),
        mobile_cand_bar_bg: theme
            .mobile
            .get("candidateBar")
            .and_then(|c| json_hex(c.get("background")))
            .map(|s| hex_rgb_only(&s))
            .unwrap_or_default(),
        mobile_cand_bar_fg: theme
            .mobile
            .get("candidateBar")
            .and_then(|c| json_hex(c.get("foreground")))
            .map(|s| hex_rgb_only(&s))
            .unwrap_or_default(),
        mobile_cand_sel_bg: theme
            .mobile
            .get("candidateBar")
            .and_then(|c| json_hex(c.get("selectedBackground")))
            .map(|s| hex_rgb_only(&s))
            .unwrap_or_default(),
        mobile_cand_sel_fg: theme
            .mobile
            .get("candidateBar")
            .and_then(|c| json_hex(c.get("selectedForeground")))
            .map(|s| hex_rgb_only(&s))
            .unwrap_or_default(),
    }
}

pub(crate) fn fallback_theme_editor(dark: bool) -> ThemeEditorModel {
    ThemeEditorModel {
        target: if dark { "dark" } else { "light" }.into(),
        theme_id: "keytao.default".into(),
        built_in: true,
        kb_background: if dark { "#181C24" } else { "#D4D8E1" }.into(),
        kb_opacity: 100.0,
        kb_has_gradient: false,
        kb_grad_stop1: if dark { "#181C24" } else { "#D4D8E1" }.into(),
        kb_grad_stop2: "#2563EB".into(),
        kb_grad_stop3: String::new(),
        kb_grad_angle: 180.0,
        kb_texture: "none".into(),
        kb_texture_color: if dark { "#FFFFFF1F" } else { "#0000001F" }.into(),
        kb_texture_scale: 100.0,
        key_background: if dark { "#2B313E" } else { "#FFFFFF" }.into(),
        key_foreground: if dark { "#F8FAFC" } else { "#0F172A" }.into(),
        key_hint_foreground: if dark { "#64748B" } else { "#94A3B8" }.into(),
        key_pressed_background: "#2563EB".into(),
        key_border_color: if dark { "#3B4354" } else { "#CBD5E1" }.into(),
        key_border_width: 0.5,
        key_corner_radius: 7.0,
        key_has_gradient: false,
        key_grad_stop1: if dark { "#2B313E" } else { "#FFFFFF" }.into(),
        key_grad_stop2: if dark { "#181C24" } else { "#D4D8E1" }.into(),
        key_grad_stop3: String::new(),
        key_grad_angle: 180.0,
        key_shadow_color: if dark { "#00000066" } else { "#0F172A28" }.into(),
        key_pressed_shadow_color: String::new(),
        key_shadow_offset_x: 0.0,
        key_shadow_offset_y: 1.5,
        key_shadow_blur: 0.0,
        key_highlight_color: String::new(),
        key_highlight_offset_x: 0.0,
        key_highlight_offset_y: 0.0,
        key_highlight_blur: 0.0,
        press_effect: "sink".into(),
        press_overlay: "none".into(),
        press_neighbors: "none".into(),
        press_duration: 80.0,
        press_effect_color: "#2563EB".into(),
        motion_key_press_duration: 95.0,
        motion_panel_transition_duration: 220.0,
        motion_tab_switch_duration: 180.0,
        motion_popup_enter_duration: 140.0,
        mobile_bg_image: String::new(),
        font_weight: "400".into(),
        pc_border_color: if dark { "#334155" } else { "#E2E8F0" }.into(),
        pc_border_width: 1.0,
        pc_padding_x: 12.0,
        pc_padding_y: 10.0,
        pc_gap: 6.0,
        pc_shadow: true,
        pc_comment_position: "inline".into(),
        pc_separator_visible: false,
        pc_separator_color: if dark { "#334155" } else { "#E2E8F0" }.into(),
        pc_nav_hide_horizontal: false,
        pc_nav_hide_horizontal_embedded: false,
        pc_nav_hide_vertical: false,
        pc_nav_hide_vertical_embedded: false,
        pc_cand_bg: String::new(),
        pc_cand_fg: if dark { "#F1F5F9" } else { "#0F172A" }.into(),
        pc_sel_bg: "#2563EB".into(),
        pc_sel_fg: "#FFFFFF".into(),
        pc_mode_bg: if dark { "#1E222B" } else { "#FFFFFF" }.into(),
        pc_mode_fg: if dark { "#F8FAFC" } else { "#0F172A" }.into(),
        key_font_scale: 100.0,
        key_hint_font_scale: 100.0,
        mobile_toolbar_bg: String::new(),
        mobile_toolbar_fg: String::new(),
        mobile_toolbar_accent: String::new(),
        mobile_cand_bar_bg: String::new(),
        mobile_cand_bar_fg: String::new(),
        mobile_cand_sel_bg: String::new(),
        mobile_cand_sel_fg: String::new(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use keytao_theme::{EffectiveColorScheme, UiColorScheme};

    fn parse_hex(hex: &str, under: Rgb) -> Rgb {
        let s = hex.trim_start_matches('#');
        let r = u8::from_str_radix(&s[0..2], 16).unwrap();
        let g = u8::from_str_radix(&s[2..4], 16).unwrap();
        let b = u8::from_str_radix(&s[4..6], 16).unwrap();
        let a = if s.len() == 8 {
            u8::from_str_radix(&s[6..8], 16).unwrap()
        } else {
            255
        };
        Rgb::from_rgba(
            RgbaColor {
                red: r,
                green: g,
                blue: b,
                alpha: a,
            },
            under,
        )
    }

    fn assert_palette_readable(label: &str, p: &AppPaletteModel, dark: bool) {
        let ground = parse_hex(&p.ground, if dark { DARK_BASE_GROUND } else { LIGHT_BASE_GROUND });
        let surface = parse_hex(&p.surface, ground);
        let surface_alt = parse_hex(&p.surface_alt, ground);
        let control_bg = parse_hex(&p.control_bg, ground);
        let code_bg = parse_hex(&p.code_bg, ground);
        let hero_start = parse_hex(&p.hero_start, ground);
        let hero_end = parse_hex(&p.hero_end, ground);
        let hairline = parse_hex(&p.hairline, surface);
        let hairline_strong = parse_hex(&p.hairline_strong, surface);
        let ink = parse_hex(&p.ink, surface);
        let muted = parse_hex(&p.muted, surface);
        let subtle = parse_hex(&p.subtle, surface);
        let accent = parse_hex(&p.accent, surface);
        let accent_prominent = parse_hex(&p.accent_prominent, surface);
        let accent_fg = parse_hex(&p.accent_fg, accent);
        let accent_soft_surface = parse_hex(&p.accent_soft, surface);
        let accent_soft_ground = parse_hex(&p.accent_soft, ground);
        let success = parse_hex(&p.success, surface);
        let success_bg = parse_hex(&p.success_bg, surface);
        let warning = parse_hex(&p.warning, surface);
        let warning_bg = parse_hex(&p.warning_bg, surface);
        let danger = parse_hex(&p.danger, surface);
        let danger_prominent = parse_hex(&p.danger_prominent, surface);
        let danger_bg = parse_hex(&p.danger_bg, surface);

        // 1. Surface polarity & card elevation
        if dark {
            assert!(
                ground.luminance() < surface.luminance() && surface.luminance() <= 0.025,
                "{label}: dark surface polarity failed (ground={} lum={:.4}, surface={} lum={:.4})",
                p.ground, ground.luminance(), p.surface, surface.luminance()
            );
        } else {
            assert!(
                surface.luminance() > ground.luminance() && ground.luminance() >= 0.78,
                "{label}: light surface polarity failed (ground={} lum={:.4}, surface={} lum={:.4})",
                p.ground, ground.luminance(), p.surface, surface.luminance()
            );
        }

        // 2. Primary, muted, and subtle text across every surface
        for (bg_name, bg) in [
            ("ground", ground),
            ("surface", surface),
            ("surface_alt", surface_alt),
            ("control_bg", control_bg),
            ("code_bg", code_bg),
            ("hero_start", hero_start),
            ("hero_end", hero_end),
            ("accent_soft_surface", accent_soft_surface),
            ("accent_soft_ground", accent_soft_ground),
            ("success_bg", success_bg),
            ("warning_bg", warning_bg),
            ("danger_bg", danger_bg),
        ] {
            let ratio = ink.contrast(bg);
            assert!(
                ratio >= 7.0,
                "{label}: ink {} on {bg_name} contrast {ratio:.2} < 7.0",
                p.ink
            );
        }
        for (bg_name, bg) in [
            ("ground", ground),
            ("surface", surface),
            ("surface_alt", surface_alt),
            ("control_bg", control_bg),
            ("code_bg", code_bg),
            ("hero_start", hero_start),
            ("hero_end", hero_end),
        ] {
            let ratio = muted.contrast(bg);
            assert!(
                ratio >= 5.0,
                "{label}: muted {} on {bg_name} contrast {ratio:.2} < 5.0",
                p.muted
            );
        }
        for (bg_name, bg) in [
            ("ground", ground),
            ("surface", surface),
            ("surface_alt", surface_alt),
            ("control_bg", control_bg),
            ("code_bg", code_bg),
        ] {
            let ratio = subtle.contrast(bg);
            assert!(
                ratio >= 4.5,
                "{label}: subtle {} on {bg_name} contrast {ratio:.2} < 4.5",
                p.subtle
            );
        }

        // 3. Accent text readability on surfaces & accentSoft badges
        for (bg_name, bg) in [
            ("ground", ground),
            ("surface", surface),
            ("surface_alt", surface_alt),
            ("control_bg", control_bg),
            ("accent_soft_surface", accent_soft_surface),
            ("accent_soft_ground", accent_soft_ground),
        ] {
            let ratio = accent.contrast(bg);
            assert!(
                ratio >= 4.5,
                "{label}: accent {} on {bg_name} contrast {ratio:.2} < 4.5",
                p.accent
            );
        }
        assert!(
            accent_fg.contrast(accent) >= 4.5,
            "{label}: accent_fg {} on accent {} contrast {:.2} < 4.5",
            p.accent_fg, p.accent, accent_fg.contrast(accent)
        );

        // 4. Prominent button fills: crisp white ink (>= 4.5) AND clear surface contrast (>= 3.0)
        assert!(
            accent_prominent.contrast(WHITE) >= 4.5,
            "{label}: white ink on accent_prominent {} contrast {:.2} < 4.5",
            p.accent_prominent, accent_prominent.contrast(WHITE)
        );
        assert!(
            accent_prominent.contrast(ground) >= 3.0 && accent_prominent.contrast(surface) >= 3.0,
            "{label}: accent_prominent {} vs ground/surface contrast {:.2}/{:.2} < 3.0",
            p.accent_prominent, accent_prominent.contrast(ground), accent_prominent.contrast(surface)
        );
        assert!(
            danger_prominent.contrast(WHITE) >= 4.5
                && danger_prominent.contrast(ground) >= 3.0
                && danger_prominent.contrast(surface) >= 3.0,
            "{label}: danger_prominent {} contrast failed",
            p.danger_prominent
        );

        // 5. Semantic status text on surfaces and their own pill backgrounds
        for (name, fg, bg) in [
            ("success", success, success_bg),
            ("warning", warning, warning_bg),
            ("danger", danger, danger_bg),
        ] {
            assert!(
                fg.contrast(ground) >= 4.5
                    && fg.contrast(surface) >= 4.5
                    && fg.contrast(bg) >= 4.5,
                "{label}: {name} contrast failed (g={:.2}, s={:.2}, bg={:.2})",
                fg.contrast(ground), fg.contrast(surface), fg.contrast(bg)
            );
        }

        // 6. Visible card & control borders
        assert!(
            hairline.contrast(surface) >= 1.30,
            "{label}: hairline {} on surface {} contrast {:.2} < 1.30",
            p.hairline, p.surface, hairline.contrast(surface)
        );
        assert!(
            hairline_strong.contrast(surface) >= 1.70,
            "{label}: hairline_strong {} on surface {} contrast {:.2} < 1.70",
            p.hairline_strong, p.surface, hairline_strong.contrast(surface)
        );
    }

    #[test]
    fn all_builtin_themes_meet_wcag_contrast_in_light_and_dark() {
        let dir = std::env::temp_dir().join(format!(
            "keytao-exact-palette-audit-{}",
            std::process::id()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let theme_path = dir.join("theme.yaml");

        let themes = keytao_theme::theme_store::list_themes(&theme_path).unwrap();
        assert!(
            themes.len() >= 30,
            "expected all bundled themes, got {}",
            themes.len()
        );

        for item in &themes {
            keytao_theme::theme_store::apply_theme(&theme_path, &item.id).unwrap();
            for dark in [false, true] {
                let eff = if dark {
                    EffectiveColorScheme::Dark
                } else {
                    EffectiveColorScheme::Light
                };
                let resolved =
                    keytao_theme::theme_store::read_current_theme_source(&theme_path)
                        .ok()
                        .flatten()
                        .map(|source| keytao_theme::source::resolve_theme_source(&source, eff))
                        .unwrap_or_else(|| {
                            keytao_theme::resolve_theme_from_paths_with_system_scheme(
                                keytao_theme::default_bundled_theme_path().as_deref(),
                                Some(theme_path.as_path()),
                                eff,
                            )
                        });
                let palette = palette_from_skin(&resolved, dark, item.name.clone());
                let mode = if dark { "dark" } else { "light" };
                assert_palette_readable(&format!("{} ({mode})", item.id), &palette, dark);
            }
        }
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn extreme_custom_accents_and_backgrounds_remain_readable_in_both_modes() {
        let cases = [
            ("#FFFFFF", "#FFFFFF"),
            ("#000000", "#000000"),
            ("#FFFF00", "#111111"),
            ("#00FFFF", "#FAF7F2"),
            ("#00FF00", "#9BBC0F"),
            ("#FFE4E6", "#FFF5F7"),
            ("#0A0E2A", "#050712"),
        ];
        for (accent_hex, bg_hex) in cases {
            for dark in [false, true] {
                let eff = if dark {
                    EffectiveColorScheme::Dark
                } else {
                    EffectiveColorScheme::Light
                };
                let ui_scheme = if dark {
                    UiColorScheme::Dark
                } else {
                    UiColorScheme::Light
                };
                let resolved = keytao_theme::resolve_candidate_panel_preview_from_paths(
                    keytao_theme::default_bundled_theme_path().as_deref(),
                    None,
                    eff,
                    ui_scheme,
                    accent_hex,
                    16.0,
                    None,
                    bg_hex,
                )
                .unwrap();
                let palette = palette_from_skin(&resolved, dark, "custom".into());
                let mode = if dark { "dark" } else { "light" };
                assert_palette_readable(
                    &format!("custom(accent={accent_hex},bg={bg_hex},{mode})"),
                    &palette,
                    dark,
                );
            }
        }
    }

    #[test]
    fn punctuation_keys_stay_character_style_unless_accent_is_explicit() {
        let kb = serde_json::json!({
            "key": { "background": { "red": 255, "green": 255, "blue": 255, "alpha": 255 } },
            "keyTypes": { "character": {}, "function": { "background": { "red": 180, "green": 200, "blue": 255, "alpha": 255 } } },
            "keyClasses": { "accent": { "background": { "red": 100, "green": 150, "blue": 255, "alpha": 255 } } }
        });
        for ch in [",", ".", "，", "。"] {
            let plain = resolve_key_cell_style(Some(&kb), 3, ch, "input", ch, false, false, "#2563eb", false);
            assert_eq!(plain.get("background").unwrap()["red"], 255, "plain {ch} must stay character bg");
            let accented = resolve_key_cell_style(Some(&kb), 3, ch, "input", ch, false, true, "#2563eb", false);
            assert_eq!(accented.get("background").unwrap()["red"], 100, "accented {ch} must use accent bg");
        }
    }
}
