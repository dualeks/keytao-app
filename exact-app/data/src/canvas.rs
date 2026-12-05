//! Canvas 2D surfaces for KeyTao Exact App.
//!
//! - `stageDots(dark: bool, accent: string)`: studio dot-matrix backdrop with subtle accent aura.
//! - `schemeKeycaps(name: string, accent: string, dark: bool)`: sculpted 3D dual keycap cluster.
//! - `miniKeycap(glyph: string, accent: string, dark: bool)`: crisp single 3D keycap icon badge.
//! - `kbTexture(pattern: string, color: string, scale: number)`: Canvas Engine v2 procedural keyboard background texture (`grain`, `dots`, `grid`, `scanlines`).
//! - `kbPressFx(...)`: 60fps Canvas 2D live preview for all 12 pressEffect body modes, 8 pressOverlay particle/text modes, 4 pressNeighbors modes, pressDuration, and pressEffectColor.

use exact_runner::{
    exact_canvas::{Context2d, DrawError, Frame},
    Value,
};
use std::{
    f64::consts::{PI, TAU},
    sync::{Mutex, OnceLock},
    time::Instant,
};

pub fn draw(
    surface: &str,
    args: &[Value],
    ctx: &Context2d,
    frame: &Frame,
) -> Result<bool, DrawError> {
    match surface {
        "stageDots" => draw_stage_dots(args, ctx, frame),
        "schemeKeycaps" => draw_scheme_keycaps(args, ctx, frame),
        "miniKeycap" => draw_mini_keycap(args, ctx, frame),
        "kbTexture" => draw_kb_texture(args, ctx, frame),
        "kbPressFx" => draw_kb_press_fx(args, ctx, frame),
        _ => Err(DrawError::Message(format!("unknown 2D surface `{surface}`"))),
    }
}

fn draw_stage_dots(args: &[Value], ctx: &Context2d, frame: &Frame) -> Result<bool, DrawError> {
    let dark = args.first().and_then(Value::as_bool).unwrap_or(false);
    let accent = args
        .get(1)
        .and_then(Value::as_str)
        .unwrap_or("#2563EB");
    let (ar, ag, ab) = parse_hex_rgb(accent).unwrap_or((37, 99, 235));

    let w = frame.width;
    let h = frame.height;
    if w <= 0.0 || h <= 0.0 {
        return Ok(false);
    }

    ctx.save();
    if let Ok(bg) = ctx.create_linear_gradient(0.0, 0.0, w, h) {
        if dark {
            let _ = bg.add_color_stop(0.0, "#10131a");
            let _ = bg.add_color_stop(0.55, "#151a24");
            let _ = bg.add_color_stop(1.0, "#10141c");
        } else {
            let _ = bg.add_color_stop(0.0, "#f6f8fc");
            let _ = bg.add_color_stop(0.55, "#eef2f9");
            let _ = bg.add_color_stop(1.0, "#e9eef7");
        }
        ctx.set_fill_style_canvas_gradient(&bg);
    } else {
        ctx.set_fill_style_str(if dark { "#121620" } else { "#f2f5fa" });
    }
    ctx.fill_rect(0.0, 0.0, w, h);

    // Soft studio ambient glow tied directly to the active theme accent
    if let Ok(glow) = ctx.create_linear_gradient(0.0, 0.0, w, h) {
        let alpha = if dark { 0.18 } else { 0.11 };
        let _ = glow.add_color_stop(0.0, &format!("rgba({ar}, {ag}, {ab}, {alpha})"));
        let _ = glow.add_color_stop(0.5, &format!("rgba({ar}, {ag}, {ab}, 0.02)"));
        let _ = glow.add_color_stop(1.0, &format!("rgba({ar}, {ag}, {ab}, {alpha})"));
        ctx.set_fill_style_canvas_gradient(&glow);
        ctx.fill_rect(0.0, 0.0, w, h);
    }

    // Crisp 18px architectural dot matrix
    ctx.set_fill_style_str(if dark {
        "rgba(255, 255, 255, 0.085)"
    } else {
        "rgba(15, 23, 42, 0.075)"
    });
    let step = 18.0;
    let mut y = 12.0;
    while y < h {
        let mut x = 12.0;
        while x < w {
            ctx.begin_path();
            let _ = ctx.arc(x, y, 1.05, 0.0, TAU);
            ctx.fill();
            x += step;
        }
        y += step;
    }

    // Subtle hairline frame
    ctx.set_stroke_style_str(if dark {
        "rgba(255, 255, 255, 0.09)"
    } else {
        "rgba(15, 23, 42, 0.08)"
    });
    ctx.set_line_width(1.0);
    ctx.begin_path();
    let _ = ctx.round_rect_with_f64(0.5, 0.5, (w - 1.0).max(0.0), (h - 1.0).max(0.0), 14.0);
    ctx.stroke();

    ctx.restore();
    Ok(false)
}

fn draw_scheme_keycaps(args: &[Value], ctx: &Context2d, frame: &Frame) -> Result<bool, DrawError> {
    let scheme_name = args.first().and_then(Value::as_str).unwrap_or("键道");
    let raw_accent = args
        .get(1)
        .and_then(Value::as_str)
        .filter(|s| s.starts_with('#') && (s.len() == 7 || s.len() == 9))
        .unwrap_or("#2563EB");
    let dark = args.get(2).and_then(Value::as_bool).unwrap_or(false);

    let w = frame.width;
    let h = frame.height;
    if w <= 0.0 || h <= 0.0 {
        return Ok(false);
    }

    let (ar, ag, ab) = parse_hex_rgb(raw_accent).unwrap_or((37, 99, 235));
    let accent_hex = format!("#{ar:02x}{ag:02x}{ab:02x}");
    let accent_light = format!(
        "rgb({}, {}, {})",
        (ar as u16 + 52).min(255),
        (ag as u16 + 52).min(255),
        (ab as u16 + 52).min(255)
    );
    let accent_dark = format!(
        "rgb({}, {}, {})",
        (ar as f64 * 0.66) as u8,
        (ag as f64 * 0.66) as u8,
        (ab as f64 * 0.66) as u8
    );
    let accent_fg = if contrast_ratio(ar, ag, ab, 255, 255, 255)
        >= contrast_ratio(ar, ag, ab, 15, 23, 42)
    {
        "#ffffff"
    } else {
        "#0f172a"
    };

    ctx.save();

    // Sculpted badge tray with gradient tint
    if let Ok(bg) = ctx.create_linear_gradient(0.0, 0.0, w, h) {
        let a1 = if dark { 0.28 } else { 0.18 };
        let a2 = if dark { 0.08 } else { 0.05 };
        let _ = bg.add_color_stop(0.0, &format!("rgba({ar}, {ag}, {ab}, {a1})"));
        let _ = bg.add_color_stop(1.0, &format!("rgba({ar}, {ag}, {ab}, {a2})"));
        ctx.set_fill_style_canvas_gradient(&bg);
    } else {
        ctx.set_fill_style_str(&format!("rgba({ar}, {ag}, {ab}, 0.14)"));
    }
    ctx.begin_path();
    let _ = ctx.round_rect_with_f64(0.0, 0.0, w, h, 16.0);
    ctx.fill();

    // Inner glass border
    ctx.set_stroke_style_str(&format!(
        "rgba({ar}, {ag}, {ab}, {})",
        if dark { 0.34 } else { 0.24 }
    ));
    ctx.set_line_width(1.0);
    ctx.begin_path();
    let _ = ctx.round_rect_with_f64(0.5, 0.5, (w - 1.0).max(0.0), (h - 1.0).max(0.0), 15.5);
    ctx.stroke();

    // Dual orbital rings
    ctx.set_stroke_style_str(&format!(
        "rgba({ar}, {ag}, {ab}, {})",
        if dark { 0.32 } else { 0.24 }
    ));
    ctx.set_line_width(1.25);
    ctx.begin_path();
    let _ = ctx.ellipse(w * 0.50, h * 0.54, w * 0.42, h * 0.33, -0.24, 0.0, TAU);
    ctx.stroke();

    ctx.set_stroke_style_str(if dark {
        "rgba(255, 255, 255, 0.10)"
    } else {
        "rgba(15, 23, 42, 0.08)"
    });
    ctx.set_line_width(1.0);
    ctx.begin_path();
    let _ = ctx.ellipse(w * 0.52, h * 0.48, w * 0.36, h * 0.26, 0.28, 0.0, TAU);
    ctx.stroke();

    // Secondary neutral keycap (top-left)
    let (back_base, back_top, back_hi, back_fg) = if dark {
        ("#1e2430", "#2c3446", "#3a445a", "#cbd5e1")
    } else {
        ("#cbd5e1", "#f8fafc", "#ffffff", "#475569")
    };
    draw_keycap(
        ctx,
        w * 0.12,
        h * 0.14,
        w * 0.42,
        h * 0.52,
        back_base,
        back_top,
        back_hi,
        back_fg,
        "K",
    );

    // Primary sculpted accent keycap (bottom-right)
    let glyph: String = scheme_name
        .chars()
        .find(|c| !c.is_whitespace())
        .map(|c| c.to_string())
        .unwrap_or_else(|| "键".to_string());
    draw_keycap(
        ctx,
        w * 0.40,
        h * 0.24,
        w * 0.48,
        h * 0.60,
        &accent_dark,
        &accent_hex,
        &accent_light,
        accent_fg,
        &glyph,
    );

    ctx.restore();
    Ok(false)
}

fn draw_mini_keycap(args: &[Value], ctx: &Context2d, frame: &Frame) -> Result<bool, DrawError> {
    let raw_glyph = args.first().and_then(Value::as_str).unwrap_or("键");
    let raw_accent = args
        .get(1)
        .and_then(Value::as_str)
        .filter(|s| s.starts_with('#') && (s.len() == 7 || s.len() == 9))
        .unwrap_or("#2563EB");
    let _dark = args.get(2).and_then(Value::as_bool).unwrap_or(false);

    let w = frame.width;
    let h = frame.height;
    if w <= 0.0 || h <= 0.0 {
        return Ok(false);
    }

    let (ar, ag, ab) = parse_hex_rgb(raw_accent).unwrap_or((37, 99, 235));
    let accent_hex = format!("#{ar:02x}{ag:02x}{ab:02x}");
    let accent_light = format!(
        "rgb({}, {}, {})",
        (ar as u16 + 48).min(255),
        (ag as u16 + 48).min(255),
        (ab as u16 + 48).min(255)
    );
    let accent_dark = format!(
        "rgb({}, {}, {})",
        (ar as f64 * 0.66) as u8,
        (ag as f64 * 0.66) as u8,
        (ab as f64 * 0.66) as u8
    );
    let accent_fg = if contrast_ratio(ar, ag, ab, 255, 255, 255)
        >= contrast_ratio(ar, ag, ab, 15, 23, 42)
    {
        "#ffffff"
    } else {
        "#0f172a"
    };
    let glyph: String = raw_glyph
        .chars()
        .find(|c| !c.is_whitespace())
        .map(|c| c.to_string())
        .unwrap_or_else(|| "键".to_string());

    ctx.save();
    draw_keycap(
        ctx,
        3.0,
        2.0,
        (w - 6.0).max(8.0),
        (h - 7.0).max(8.0),
        &accent_dark,
        &accent_hex,
        &accent_light,
        accent_fg,
        &glyph,
    );
    ctx.restore();
    Ok(false)
}

#[allow(clippy::too_many_arguments)]
fn draw_keycap(
    ctx: &Context2d,
    x: f64,
    y: f64,
    w: f64,
    h: f64,
    base_color: &str,
    top_color: &str,
    highlight_color: &str,
    text_color: &str,
    label: &str,
) {
    let r = (w.min(h) * 0.22).clamp(6.0, 12.0);
    // Drop shadow + extruded skirt
    ctx.save();
    ctx.set_shadow_color("rgba(15, 23, 42, 0.26)");
    ctx.set_shadow_blur(9.0);
    ctx.set_shadow_offset_y(3.5);
    ctx.set_fill_style_str(base_color);
    ctx.begin_path();
    let _ = ctx.round_rect_with_f64(x, y + 3.5, w, h, r);
    ctx.fill();
    ctx.restore();

    // Top sculpted deck
    if let Ok(deck) = ctx.create_linear_gradient(x, y, x, y + h - 4.0) {
        let _ = deck.add_color_stop(0.0, highlight_color);
        let _ = deck.add_color_stop(1.0, top_color);
        ctx.set_fill_style_canvas_gradient(&deck);
    } else {
        ctx.set_fill_style_str(top_color);
    }
    ctx.begin_path();
    let _ = ctx.round_rect_with_f64(x + 1.5, y, (w - 3.0).max(4.0), (h - 4.0).max(4.0), (r - 1.0).max(4.0));
    ctx.fill();

    // Specular top edge sheen
    ctx.set_stroke_style_str("rgba(255, 255, 255, 0.28)");
    ctx.set_line_width(1.0);
    ctx.begin_path();
    let _ = ctx.round_rect_with_f64(
        x + 2.0,
        y + 0.5,
        (w - 4.0).max(4.0),
        (h - 5.0).max(4.0),
        (r - 1.5).max(3.5),
    );
    ctx.stroke();

    // Legend glyph
    let font_px = (h * 0.46).clamp(12.0, 22.0);
    ctx.set_fill_style_str(text_color);
    ctx.set_font(&format!("700 {font_px:.0}px -apple-system, sans-serif"));
    ctx.set_text_align("center");
    ctx.set_text_baseline("middle");
    let _ = ctx.fill_text(label, x + w * 0.5, y + (h - 4.0) * 0.52);
}

fn parse_hex_rgba(hex: &str) -> Option<(u8, u8, u8, u8)> {
    let stripped = hex.strip_prefix('#')?;
    if stripped.len() < 6 {
        return None;
    }
    let r = u8::from_str_radix(&stripped[0..2], 16).ok()?;
    let g = u8::from_str_radix(&stripped[2..4], 16).ok()?;
    let b = u8::from_str_radix(&stripped[4..6], 16).ok()?;
    let a = if stripped.len() >= 8 {
        u8::from_str_radix(&stripped[6..8], 16).ok()?
    } else {
        255
    };
    Some((r, g, b, a))
}

fn lowbias32(mut x: u32) -> u32 {
    x ^= x >> 16;
    x = x.wrapping_mul(0x7FEB_352D);
    x ^= x >> 15;
    x = x.wrapping_mul(0x846C_A68B);
    x ^= x >> 16;
    x
}

/// Procedural keyboard background texture following `docs/theme-spec.md` (A.3).
fn draw_kb_texture(args: &[Value], ctx: &Context2d, frame: &Frame) -> Result<bool, DrawError> {
    let pattern = args.first().and_then(Value::as_str).unwrap_or("");
    let color = args.get(1).and_then(Value::as_str).unwrap_or("");
    let scale = args
        .get(2)
        .and_then(Value::as_number)
        .unwrap_or(1.0)
        .clamp(0.5, 2.0);
    let w = frame.width;
    let h = frame.height;
    if w <= 0.0 || h <= 0.0 || pattern.is_empty() || pattern == "none" {
        return Ok(false);
    }
    let Some((r, g, b, raw_a)) = parse_hex_rgba(color) else {
        return Ok(false);
    };
    // Spec A.3 caps texture color alpha at 0x80.
    let clamped_a = raw_a.min(0x80);
    if clamped_a == 0 {
        return Ok(false);
    }
    let base_alpha = clamped_a as f64 / 255.0;

    ctx.save();
    match pattern {
        "scanlines" => {
            let cell = scale.max(0.5);
            let step = 3.0 * cell;
            ctx.set_fill_style_str(&format!("rgba({r}, {g}, {b}, {base_alpha:.4})"));
            ctx.begin_path();
            let mut y = 0.0;
            while y < h {
                ctx.rect(0.0, y, w, cell);
                y += step;
            }
            ctx.fill();
        }
        "grid" => {
            let cell = scale.max(0.5);
            let step = 16.0 * cell;
            ctx.set_fill_style_str(&format!("rgba({r}, {g}, {b}, {base_alpha:.4})"));
            ctx.begin_path();
            let mut x = 0.0;
            while x < w {
                ctx.rect(x, 0.0, cell, h);
                x += step;
            }
            let mut y = 0.0;
            while y < h {
                ctx.rect(0.0, y, w, cell);
                y += step;
            }
            ctx.fill();
        }
        "dots" => {
            let cell = scale.max(0.5);
            let step = 8.0 * cell;
            let radius = 1.5 * cell;
            let half = 4.0 * cell;
            ctx.set_fill_style_str(&format!("rgba({r}, {g}, {b}, {base_alpha:.4})"));
            ctx.begin_path();
            let mut y = half;
            while y < h + radius {
                let mut x = half;
                while x < w + radius {
                    ctx.move_to(x + radius, y);
                    let _ = ctx.arc(x, y, radius, 0.0, TAU);
                    x += step;
                }
                y += step;
            }
            ctx.fill();
        }
        "grain" => {
            // Match lowbias32 deterministic grain tiled over a 64-cell period in 3 fast alpha buckets.
            let cell = (scale * 2.0).max(1.5);
            let cols = (w / cell).ceil() as u32;
            let rows = (h / cell).ceil() as u32;
            const BUCKETS: [(u32, u32, f64); 3] = [
                (85, 145, 0.42),
                (145, 205, 0.72),
                (205, 256, 0.96),
            ];
            for (lo, hi, weight) in BUCKETS {
                let a = base_alpha * weight;
                ctx.set_fill_style_str(&format!("rgba({r}, {g}, {b}, {a:.4})"));
                ctx.begin_path();
                for gy in 0..rows {
                    let ty = gy & 63;
                    let py = gy as f64 * cell;
                    for gx in 0..cols {
                        let tx = gx & 63;
                        let v = lowbias32(((ty << 16) | tx) ^ 0x9E37_79B9) >> 24;
                        if v >= lo && v < hi {
                            ctx.rect(gx as f64 * cell, py, cell, cell);
                        }
                    }
                }
                ctx.fill();
            }
        }
        _ => {}
    }
    ctx.restore();
    Ok(false)
}

fn parse_hex_rgb(hex: &str) -> Option<(u8, u8, u8)> {
    let stripped = hex.strip_prefix('#')?;
    if stripped.len() < 6 {
        return None;
    }
    let r = u8::from_str_radix(&stripped[0..2], 16).ok()?;
    let g = u8::from_str_radix(&stripped[2..4], 16).ok()?;
    let b = u8::from_str_radix(&stripped[4..6], 16).ok()?;
    Some((r, g, b))
}

fn relative_luminance(r: u8, g: u8, b: u8) -> f64 {
    fn lin(c: u8) -> f64 {
        let s = c as f64 / 255.0;
        if s <= 0.03928 {
            s / 12.92
        } else {
            ((s + 0.055) / 1.055).powf(2.4)
        }
    }
    0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
}

fn contrast_ratio(r1: u8, g1: u8, b1: u8, r2: u8, g2: u8, b2: u8) -> f64 {
    let l1 = relative_luminance(r1, g1, b1);
    let l2 = relative_luminance(r2, g2, b2);
    let (hi, lo) = if l1 >= l2 { (l1, l2) } else { (l2, l1) };
    (hi + 0.05) / (lo + 0.05)
}

#[derive(Debug)]
struct PressFxAnimState {
    last_seq: u64,
    started: Instant,
}

fn press_fx_anim_state() -> &'static Mutex<PressFxAnimState> {
    static STATE: OnceLock<Mutex<PressFxAnimState>> = OnceLock::new();
    STATE.get_or_init(|| {
        Mutex::new(PressFxAnimState {
            last_seq: 0,
            started: Instant::now(),
        })
    })
}

/// Emphasized non-linear ease-out cubic-bezier(0.22, 1.0, 0.36, 1.0), matching
/// Android `KeytaoMotion.easeOut`, iOS `KeyTaoMotion.easeOut`, and Flutter `_ease`.
fn ease_out_cubic(t: f64) -> f64 {
    let x = t.clamp(0.0, 1.0);
    if x <= 0.0 {
        return 0.0;
    }
    if x >= 1.0 {
        return 1.0;
    }
    const X1: f64 = 0.22;
    const Y1: f64 = 1.0;
    const X2: f64 = 0.36;
    const Y2: f64 = 1.0;
    let mut u = x;
    for _ in 0..6 {
        let inv = 1.0 - u;
        let bx = 3.0 * inv * inv * u * X1 + 3.0 * inv * u * u * X2 + u * u * u;
        let dx = 3.0 * inv * inv * X1 + 6.0 * inv * u * (X2 - X1) + 3.0 * u * u * (1.0 - X2);
        if dx.abs() < 1e-6 {
            break;
        }
        u = (u - (bx - x) / dx).clamp(0.0, 1.0);
    }
    let inv = 1.0 - u;
    (3.0 * inv * inv * u * Y1 + 3.0 * inv * u * u * Y2 + u * u * u).clamp(0.0, 1.0)
}

fn hsv_to_rgb(h_deg: f64, s: f64, v: f64) -> (u8, u8, u8) {
    let h = ((h_deg % 360.0) + 360.0) % 360.0;
    let c = v * s;
    let x = c * (1.0 - (((h / 60.0) % 2.0) - 1.0).abs());
    let m = v - c;
    let (r1, g1, b1) = if h < 60.0 {
        (c, x, 0.0)
    } else if h < 120.0 {
        (x, c, 0.0)
    } else if h < 180.0 {
        (0.0, c, x)
    } else if h < 240.0 {
        (0.0, x, c)
    } else if h < 300.0 {
        (x, 0.0, c)
    } else {
        (c, 0.0, x)
    };
    (
        ((r1 + m).clamp(0.0, 1.0) * 255.0).round() as u8,
        ((g1 + m).clamp(0.0, 1.0) * 255.0).round() as u8,
        ((b1 + m).clamp(0.0, 1.0) * 255.0).round() as u8,
    )
}

fn rgb_to_hue(r: u8, g: u8, b: u8) -> f64 {
    let rf = r as f64 / 255.0;
    let gf = g as f64 / 255.0;
    let bf = b as f64 / 255.0;
    let max = rf.max(gf).max(bf);
    let min = rf.min(gf).min(bf);
    let d = max - min;
    if d < 1e-5 {
        return 215.0;
    }
    let h = if (max - rf).abs() < 1e-5 {
        60.0 * (((gf - bf) / d) % 6.0)
    } else if (max - gf).abs() < 1e-5 {
        60.0 * (((bf - rf) / d) + 2.0)
    } else {
        60.0 * (((rf - gf) / d) + 4.0)
    };
    (h + 360.0) % 360.0
}

const PRESS_JITTER: [f64; 12] = [
    0.12, 0.83, 0.45, 0.67, 0.29, 0.91, 0.05, 0.58, 0.36, 0.74, 0.18, 0.97,
];

const CONFETTI_RGB: [(u8, u8, u8); 5] = [
    (0xff, 0x6f, 0xa5),
    (0x3c, 0xcf, 0xa8),
    (0xff, 0xc9, 0x3c),
    (0x6c, 0x8c, 0xff),
    (0xb9, 0x8c, 0xff),
];

/// 60fps interactive press-effects overlay canvas covering the mobile keyboard preview.
fn draw_kb_press_fx(args: &[Value], ctx: &Context2d, frame: &Frame) -> Result<bool, DrawError> {
    let w = frame.width;
    let h = frame.height;
    if w <= 0.0 || h <= 0.0 {
        return Ok(false);
    }
    ctx.clear_rect(0.0, 0.0, w, h);

    let seq = args.first().and_then(Value::as_number).unwrap_or(0.0).max(0.0) as u64;
    if seq == 0 {
        return Ok(false);
    }

    let row = args.get(1).and_then(Value::as_number).unwrap_or(1.0).max(0.0);
    let col = args.get(2).and_then(Value::as_number).unwrap_or(4.0).max(0.0);
    let row_count = args.get(3).and_then(Value::as_number).unwrap_or(4.0).clamp(1.0, 8.0);
    let col_count = args.get(4).and_then(Value::as_number).unwrap_or(9.0).clamp(1.0, 14.0);
    let raw_glyph = args.get(5).and_then(Value::as_str).unwrap_or("G");
    let glyph: String = raw_glyph
        .chars()
        .find(|c| !c.is_whitespace())
        .map(|c| c.to_string())
        .unwrap_or_else(|| "键".to_string());
    let press_effect = args.get(6).and_then(Value::as_str).unwrap_or("sink");
    let press_overlay = args.get(7).and_then(Value::as_str).unwrap_or("none");
    let press_neighbors = args.get(8).and_then(Value::as_str).unwrap_or("none");
    let press_duration = args
        .get(9)
        .and_then(Value::as_number)
        .unwrap_or(80.0)
        .clamp(0.0, 200.0);
    let raw_color = args.get(10).and_then(Value::as_str).unwrap_or("#2563EB");
    let (r, g, b) = parse_hex_rgb(raw_color).unwrap_or((37, 99, 235));

    let elapsed_ms = {
        let mut st = press_fx_anim_state()
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        if st.last_seq != seq {
            st.last_seq = seq;
            st.started = Instant::now();
        }
        st.started.elapsed().as_secs_f64() * 1000.0
    };

    let instant = press_duration < 1.0;
    let body_ms = if instant {
        130.0
    } else {
        (press_duration * 2.6).clamp(180.0, 520.0)
    };
    let overlay_ms = if instant || press_overlay == "none" {
        0.0
    } else {
        match press_overlay {
            "ring" => (press_duration * 2.3).clamp(210.0, 560.0),
            "sparkle" | "confetti" => (press_duration * 2.8).clamp(250.0, 640.0),
            "stars" => (press_duration * 3.1).clamp(280.0, 680.0),
            _ => (press_duration * 3.4).clamp(320.0, 740.0),
        }
    };
    let neighbor_ms = if instant || press_neighbors == "none" {
        0.0
    } else if press_neighbors == "domino" {
        (press_duration * 3.2).clamp(280.0, 680.0)
    } else {
        (press_duration * 2.4).clamp(210.0, 560.0)
    };
    let total_ms = body_ms.max(overlay_ms).max(neighbor_ms);
    if elapsed_ms >= total_ms {
        return Ok(false);
    }

    // Geometry aligned with `mobile-keyboard-preview` in `skin.contract`:
    // top bar ~30px, key area padding 8px top/bottom, 6px left/right, row gap 6px, col gap 4px.
    let bar_h = 30.0f64.min(h * 0.25);
    let pad_x = 6.0;
    let pad_top = 8.0;
    let pad_bottom = 8.0;
    let row_gap = 6.0;
    let col_gap = 4.0;
    let avail_h = (h - bar_h - pad_top - pad_bottom).max(32.0);
    let key_h = ((avail_h - row_gap * (row_count - 1.0).max(0.0)) / row_count).clamp(24.0, 48.0);
    let avail_w = (w - pad_x * 2.0).max(40.0);
    let key_w = ((avail_w - col_gap * (col_count - 1.0).max(0.0)) / col_count).clamp(18.0, avail_w);
    let clamped_row = row.min((row_count - 1.0).max(0.0));
    let clamped_col = col.min((col_count - 1.0).max(0.0));
    let kx = pad_x + clamped_col * (key_w + col_gap);
    let ky = bar_h + pad_top + clamped_row * (key_h + row_gap);
    let cx = kx + key_w * 0.5;
    let cy = ky + key_h * 0.5;
    let kr = 7.0;
    let seed = (seq as usize) % PRESS_JITTER.len();

    ctx.save();

    // 1) Neighbor联动 FX Layer (avoid / shrink / domino / shake)
    if neighbor_ms > 0.0 && elapsed_ms < neighbor_ms {
        let nt = (elapsed_ms / neighbor_ms).clamp(0.0, 1.0);
        let bell = (PI * nt).sin();
        match press_neighbors {
            "avoid" => {
                let offsets = [(-1.0, 0.0), (1.0, 0.0), (0.0, -1.0), (0.0, 1.0)];
                ctx.set_stroke_style_str(&format!("rgba({r}, {g}, {b}, {:.3})", 0.55 * bell));
                ctx.set_line_width(1.8);
                for (dc, dr) in offsets {
                    let nc = clamped_col + dc;
                    let nr = clamped_row + dr;
                    if nc < 0.0 || nc >= col_count || nr < 0.0 || nr >= row_count {
                        continue;
                    }
                    let nx = pad_x + nc * (key_w + col_gap) + dc * 4.5 * bell;
                    let ny = bar_h + pad_top + nr * (key_h + row_gap) + dr * 3.5 * bell;
                    ctx.begin_path();
                    let _ = ctx.round_rect_with_f64(nx, ny, key_w, key_h, kr);
                    ctx.stroke();
                }
            }
            "shrink" => {
                let offsets = [(-1.0, 0.0), (1.0, 0.0), (0.0, -1.0), (0.0, 1.0)];
                let inset = 3.2 * bell;
                ctx.set_stroke_style_str(&format!("rgba({r}, {g}, {b}, {:.3})", 0.55 * bell));
                ctx.set_fill_style_str(&format!("rgba({r}, {g}, {b}, {:.3})", 0.12 * bell));
                ctx.set_line_width(1.6);
                for (dc, dr) in offsets {
                    let nc = clamped_col + dc;
                    let nr = clamped_row + dr;
                    if nc < 0.0 || nc >= col_count || nr < 0.0 || nr >= row_count {
                        continue;
                    }
                    let nx = pad_x + nc * (key_w + col_gap) + inset;
                    let ny = bar_h + pad_top + nr * (key_h + row_gap) + inset;
                    ctx.begin_path();
                    let _ = ctx.round_rect_with_f64(
                        nx,
                        ny,
                        (key_w - inset * 2.0).max(4.0),
                        (key_h - inset * 2.0).max(4.0),
                        (kr - 1.5).max(2.0),
                    );
                    ctx.fill();
                    ctx.stroke();
                }
            }
            "domino" => {
                let diag = (w * w + h * h).sqrt().max(1.0);
                let rows_i = row_count as i32;
                let cols_i = col_count as i32;
                for ri in 0..rows_i {
                    for ci in 0..cols_i {
                        if (ri as f64 - clamped_row).abs() < 0.5
                            && (ci as f64 - clamped_col).abs() < 0.5
                        {
                            continue;
                        }
                        let nx = pad_x + (ci as f64) * (key_w + col_gap);
                        let ny = bar_h + pad_top + (ri as f64) * (key_h + row_gap);
                        let dist = ((nx + key_w * 0.5 - cx).hypot(ny + key_h * 0.5 - cy)) / diag;
                        let local = ((nt - dist * 0.55) / 0.42).clamp(0.0, 1.0);
                        if local <= 0.0 || local >= 1.0 {
                            continue;
                        }
                        let k = (PI * local).sin();
                        let dy = 3.0 * k;
                        ctx.set_fill_style_str(&format!("rgba({r}, {g}, {b}, {:.3})", 0.22 * k));
                        ctx.set_stroke_style_str(&format!("rgba({r}, {g}, {b}, {:.3})", 0.55 * k));
                        ctx.set_line_width(1.3);
                        ctx.begin_path();
                        let _ = ctx.round_rect_with_f64(nx, ny + dy, key_w, key_h, kr);
                        ctx.fill();
                        ctx.stroke();
                    }
                }
            }
            "shake" => {
                let amp = (1.0 - nt) * (nt * 5.0 * PI).sin();
                let shift = amp * 5.0;
                ctx.set_stroke_style_str(&format!("rgba({r}, {g}, {b}, {:.3})", 0.65 * (1.0 - nt)));
                ctx.set_line_width(2.5);
                ctx.begin_path();
                ctx.move_to((2.0 + shift).max(1.0), bar_h + 6.0);
                ctx.line_to((2.0 + shift).max(1.0), h - 6.0);
                ctx.move_to((w - 2.0 + shift).min(w - 1.0), bar_h + 6.0);
                ctx.line_to((w - 2.0 + shift).min(w - 1.0), h - 6.0);
                ctx.stroke();
            }
            _ => {}
        }
    }

    // 2) Keycap Body FX Layer (all 12 pressEffect modes)
    if elapsed_ms < body_ms {
        let bt = (elapsed_ms / body_ms).clamp(0.0, 1.0);
        let bell = (PI * bt).sin();
        let fade = 1.0 - bt;
        if instant {
            ctx.set_fill_style_str(&format!("rgba({r}, {g}, {b}, 0.28)"));
            ctx.set_stroke_style_str(&format!("rgba({r}, {g}, {b}, 0.72)"));
            ctx.set_line_width(1.5);
            ctx.begin_path();
            let _ = ctx.round_rect_with_f64(kx, ky, key_w, key_h, kr);
            ctx.fill();
            ctx.stroke();
        } else {
            match press_effect {
                "sink" => {
                    let dy = 2.5 * bell;
                    ctx.set_fill_style_str(&format!("rgba(0, 0, 0, {:.3})", 0.16 * bell));
                    ctx.begin_path();
                    let _ = ctx.round_rect_with_f64(kx, ky + dy, key_w, key_h, kr);
                    ctx.fill();
                    ctx.set_stroke_style_str(&format!("rgba({r}, {g}, {b}, {:.3})", 0.45 * bell));
                    ctx.set_line_width(1.4);
                    ctx.stroke();
                }
                "none" => {
                    ctx.set_fill_style_str(&format!("rgba({r}, {g}, {b}, {:.3})", 0.18 * bell));
                    ctx.begin_path();
                    let _ = ctx.round_rect_with_f64(kx, ky, key_w, key_h, kr);
                    ctx.fill();
                }
                "scale" => {
                    let s = 1.0 - 0.11 * bell;
                    let sw = key_w * s;
                    let sh = key_h * s;
                    ctx.set_fill_style_str(&format!("rgba({r}, {g}, {b}, {:.3})", 0.22 * bell));
                    ctx.set_stroke_style_str(&format!("rgba({r}, {g}, {b}, {:.3})", 0.75 * bell));
                    ctx.set_line_width(1.8);
                    ctx.begin_path();
                    let _ = ctx.round_rect_with_f64(cx - sw * 0.5, cy - sh * 0.5, sw, sh, kr * s);
                    ctx.fill();
                    ctx.stroke();
                }
                "bounce" => {
                    let s = if bt < 0.42 {
                        1.0 - 0.13 * (bt / 0.42)
                    } else {
                        let u = (bt - 0.42) / 0.58;
                        0.87 + 0.25 * (PI * u).sin() + 0.13 * u
                    };
                    let sw = key_w * s;
                    let sh = key_h * s;
                    ctx.set_fill_style_str(&format!("rgba({r}, {g}, {b}, {:.3})", 0.20 * fade));
                    ctx.set_stroke_style_str(&format!("rgba({r}, {g}, {b}, {:.3})", 0.85 * fade));
                    ctx.set_line_width(2.0);
                    ctx.begin_path();
                    let _ = ctx.round_rect_with_f64(cx - sw * 0.5, cy - sh * 0.5, sw, sh, kr);
                    ctx.fill();
                    ctx.stroke();
                }
                "jelly" => {
                    let (sx, sy) = if bt < 0.3 {
                        let u = bt / 0.3;
                        (1.0 + 0.20 * u, 1.0 - 0.18 * u)
                    } else if bt < 0.55 {
                        let u = (bt - 0.3) / 0.25;
                        (1.20 - 0.30 * u, 0.82 + 0.28 * u)
                    } else if bt < 0.78 {
                        let u = (bt - 0.55) / 0.23;
                        (0.90 + 0.16 * u, 1.10 - 0.15 * u)
                    } else {
                        let u = (bt - 0.78) / 0.22;
                        (1.06 - 0.06 * u, 0.95 + 0.05 * u)
                    };
                    let sw = key_w * sx;
                    let sh = key_h * sy;
                    ctx.set_fill_style_str(&format!("rgba({r}, {g}, {b}, {:.3})", 0.22 * fade));
                    ctx.set_stroke_style_str(&format!("rgba({r}, {g}, {b}, {:.3})", 0.85 * fade));
                    ctx.set_line_width(2.0);
                    ctx.begin_path();
                    let _ = ctx.round_rect_with_f64(cx - sw * 0.5, cy - sh * 0.5, sw, sh, kr);
                    ctx.fill();
                    ctx.stroke();
                }
                "lift" => {
                    let lift = -4.5 * bell;
                    ctx.save();
                    ctx.set_shadow_color(&format!("rgba(0, 0, 0, {:.3})", 0.35 * bell));
                    ctx.set_shadow_blur(8.0);
                    ctx.set_shadow_offset_y(4.0 * bell);
                    ctx.set_fill_style_str(&format!("rgba({r}, {g}, {b}, {:.3})", 0.16 * bell));
                    ctx.set_stroke_style_str(&format!("rgba(255, 255, 255, {:.3})", 0.75 * bell));
                    ctx.set_line_width(1.6);
                    ctx.begin_path();
                    let _ = ctx.round_rect_with_f64(kx, ky + lift, key_w, key_h, kr);
                    ctx.fill();
                    ctx.stroke();
                    ctx.restore();
                }
                "glow" => {
                    ctx.save();
                    ctx.set_shadow_color(&format!("rgba({r}, {g}, {b}, {:.3})", 0.92 * bell));
                    ctx.set_shadow_blur(14.0 * bell);
                    ctx.set_fill_style_str(&format!("rgba({r}, {g}, {b}, {:.3})", 0.28 * bell));
                    ctx.set_stroke_style_str(&format!("rgba({r}, {g}, {b}, {:.3})", 0.90 * bell));
                    ctx.set_line_width(2.2);
                    ctx.begin_path();
                    let _ = ctx.round_rect_with_f64(kx, ky, key_w, key_h, kr);
                    ctx.fill();
                    ctx.stroke();
                    ctx.restore();
                }
                "flash" => {
                    ctx.set_fill_style_str(&format!("rgba({r}, {g}, {b}, {:.3})", 0.72 * fade));
                    ctx.begin_path();
                    let _ = ctx.round_rect_with_f64(kx, ky, key_w, key_h, kr);
                    ctx.fill();
                }
                "ripple" => {
                    ctx.save();
                    ctx.begin_path();
                    let _ = ctx.round_rect_with_f64(kx, ky, key_w, key_h, kr);
                    ctx.clip();
                    let max_r = (key_w * 0.5).hypot(key_h * 0.5) * 1.15;
                    ctx.set_fill_style_str(&format!("rgba({r}, {g}, {b}, {:.3})", 0.55 * fade));
                    ctx.begin_path();
                    let _ = ctx.arc(cx, cy, max_r * ease_out_cubic(bt), 0.0, TAU);
                    ctx.fill();
                    ctx.restore();
                }
                "outline" => {
                    ctx.set_stroke_style_str(&format!("rgba({r}, {g}, {b}, {:.3})", 0.95 * fade));
                    ctx.set_line_width((3.0 * bell).max(1.2));
                    ctx.begin_path();
                    let _ = ctx.round_rect_with_f64(kx + 1.0, ky + 1.0, (key_w - 2.0).max(4.0), (key_h - 2.0).max(4.0), kr);
                    ctx.stroke();
                }
                "labelPop" => {
                    let lift = -14.0 * bell;
                    let scale = 1.0 + 0.55 * bell;
                    ctx.save();
                    let _ = ctx.translate(cx, cy + lift);
                    let _ = ctx.scale(scale, scale);
                    ctx.set_fill_style_str(&format!("rgba({r}, {g}, {b}, {:.3})", 0.24 * bell));
                    ctx.begin_path();
                    let _ = ctx.round_rect_with_f64(-12.0, -12.0, 24.0, 24.0, 7.0);
                    ctx.fill();
                    ctx.set_fill_style_str(&format!("rgba({r}, {g}, {b}, {:.3})", 0.98 * fade.max(bell)));
                    ctx.set_font("700 16px -apple-system, sans-serif");
                    ctx.set_text_align("center");
                    ctx.set_text_baseline("middle");
                    let _ = ctx.fill_text(&glyph, 0.0, 0.0);
                    ctx.restore();
                }
                "colorCycle" => {
                    let base_h = rgb_to_hue(r, g, b);
                    let hue = (base_h + 47.0 * (seq as f64) + 120.0 * bt) % 360.0;
                    let (cr, cg, cb) = hsv_to_rgb(hue, 0.85, 0.96);
                    ctx.set_fill_style_str(&format!("rgba({cr}, {cg}, {cb}, {:.3})", 0.56 * fade));
                    ctx.set_stroke_style_str(&format!("rgba({cr}, {cg}, {cb}, {:.3})", 0.92 * fade));
                    ctx.set_line_width(1.8);
                    ctx.begin_path();
                    let _ = ctx.round_rect_with_f64(kx, ky, key_w, key_h, kr);
                    ctx.fill();
                    ctx.stroke();
                }
                _ => {}
            }
        }
    }

    // 3) Particle / Text Overlay FX Layer (all 8 pressOverlay modes)
    if overlay_ms > 0.0 && elapsed_ms < overlay_ms {
        let ot = (elapsed_ms / overlay_ms).clamp(0.0, 1.0);
        let fade = 1.0 - ot;
        match press_overlay {
            "ring" => {
                let k = 1.0 + 0.80 * ease_out_cubic(ot);
                let rw = key_w * k;
                let rh = key_h * k;
                ctx.set_stroke_style_str(&format!("rgba({r}, {g}, {b}, {:.3})", 0.92 * fade));
                ctx.set_line_width(2.2);
                ctx.begin_path();
                let _ = ctx.round_rect_with_f64(cx - rw * 0.5, cy - rh * 0.5, rw, rh, kr * k);
                ctx.stroke();
            }
            "sparkle" => {
                let e = ease_out_cubic(ot);
                ctx.set_fill_style_str(&format!("rgba({r}, {g}, {b}, {:.3})", fade));
                for i in 0..8 {
                    let j = PRESS_JITTER[(i + seed) % PRESS_JITTER.len()];
                    let angle = (i as f64) * (PI / 4.0) + 0.5 * j;
                    let dist = (28.0 + 22.0 * j) * e;
                    let px = cx + angle.cos() * dist;
                    let py = cy + angle.sin() * dist;
                    let rad = 3.4 * (1.0 - 0.5 * ot);
                    ctx.begin_path();
                    let _ = ctx.arc(px, py, rad, 0.0, TAU);
                    ctx.fill();
                }
            }
            "confetti" => {
                let e = ease_out_cubic(ot);
                for i in 0..12 {
                    let j = PRESS_JITTER[(i + seed) % PRESS_JITTER.len()];
                    let angle = (i as f64) * (PI / 6.0) + 0.5 * j;
                    let dist = (28.0 + 24.0 * j) * e;
                    let px = cx + angle.cos() * dist;
                    let py = cy + angle.sin() * dist + 20.0 * ot * ot;
                    let (cr, cg, cb) = CONFETTI_RGB[i % CONFETTI_RGB.len()];
                    ctx.save();
                    let _ = ctx.translate(px, py);
                    let _ = ctx.rotate(j * TAU * ot);
                    ctx.set_fill_style_str(&format!("rgba({cr}, {cg}, {cb}, {:.3})", fade));
                    ctx.fill_rect(-2.5, -4.5, 5.0, 9.0);
                    ctx.restore();
                }
            }
            "stars" => {
                let star_life = (overlay_ms - 140.0).max(120.0);
                for i in 0..5 {
                    let age = elapsed_ms - 36.0 * (i as f64);
                    if age < 0.0 || age >= star_life {
                        continue;
                    }
                    let p = age / star_life;
                    let j = PRESS_JITTER[(i + seed) % PRESS_JITTER.len()];
                    let j2 = PRESS_JITTER[(2 * i + 7 + seed) % PRESS_JITTER.len()];
                    let px = cx + (j - 0.5) * 1.9 * key_w;
                    let py = cy + (j2 - 0.5) * 1.7 * key_h;
                    let sz = (10.0 + 8.0 * j) * (0.2 + 0.8 * p);
                    let alpha = if p < 0.3 { p / 0.3 } else { (1.0 - p) / 0.7 };
                    ctx.save();
                    let _ = ctx.translate(px, py);
                    let _ = ctx.rotate((PI * 0.5) * p);
                    ctx.set_fill_style_str(&format!("rgba({r}, {g}, {b}, {:.3})", alpha));
                    ctx.begin_path();
                    ctx.move_to(0.0, -0.5 * sz);
                    ctx.line_to(0.14 * sz, -0.14 * sz);
                    ctx.line_to(0.5 * sz, 0.0);
                    ctx.line_to(0.14 * sz, 0.14 * sz);
                    ctx.line_to(0.0, 0.5 * sz);
                    ctx.line_to(-0.14 * sz, 0.14 * sz);
                    ctx.line_to(-0.5 * sz, 0.0);
                    ctx.line_to(-0.14 * sz, -0.14 * sz);
                    ctx.close_path();
                    ctx.fill();
                    ctx.restore();
                }
            }
            "bubble" => {
                let by = cy - 42.0 * ot;
                let s = 1.0 + 0.45 * ot;
                ctx.save();
                let _ = ctx.translate(cx, by);
                let _ = ctx.scale(s, s);
                ctx.set_fill_style_str(&format!("rgba({r}, {g}, {b}, {:.3})", 0.18 * fade));
                ctx.set_stroke_style_str(&format!("rgba({r}, {g}, {b}, {:.3})", 0.70 * fade));
                ctx.set_line_width(1.4);
                ctx.begin_path();
                let _ = ctx.arc(0.0, 0.0, 12.0, 0.0, TAU);
                ctx.fill();
                ctx.stroke();
                ctx.set_fill_style_str(&format!("rgba({r}, {g}, {b}, {:.3})", fade));
                ctx.set_font("700 15px -apple-system, sans-serif");
                ctx.set_text_align("center");
                ctx.set_text_baseline("middle");
                let _ = ctx.fill_text(&glyph, 0.0, 0.0);
                ctx.restore();
            }
            "wave" => {
                let max_r = cx.max(w - cx).hypot(cy.max(h - cy));
                ctx.set_stroke_style_str(&format!("rgba({r}, {g}, {b}, {:.3})", 0.82 * fade));
                ctx.set_line_width(3.0);
                ctx.begin_path();
                let _ = ctx.arc(cx, cy, max_r * ot, 0.0, TAU);
                ctx.stroke();
            }
            "ink" => {
                let scale = 0.25 + 1.15 * ease_out_cubic(ot);
                for i in 0..3 {
                    let j = PRESS_JITTER[(i + seed) % PRESS_JITTER.len()];
                    let rx = key_w * (0.48 + 0.36 * j) * scale;
                    let ry = rx * (0.78 + 0.38 * j);
                    ctx.save();
                    let _ = ctx.translate(cx, cy);
                    let _ = ctx.rotate(j * TAU);
                    ctx.set_fill_style_str(&format!("rgba({r}, {g}, {b}, {:.3})", 0.36 * fade));
                    ctx.begin_path();
                    let _ = ctx.ellipse(0.0, 0.0, rx, ry, 0.0, 0.0, TAU);
                    ctx.fill();
                    ctx.restore();
                }
            }
            "charFly" => {
                let e = ease_out_cubic(ot);
                let ax = 36.0;
                let ay = bar_h * 0.5;
                let fx = cx + (ax - cx) * e;
                let fy = cy + (ay - cy) * e - 18.0 * (PI * e).sin();
                let s = 1.05 - 0.38 * ot;
                // Faint trajectory trail
                ctx.set_stroke_style_str(&format!("rgba({r}, {g}, {b}, {:.3})", 0.38 * fade));
                ctx.set_line_width(1.8);
                ctx.begin_path();
                ctx.move_to(cx, cy);
                ctx.line_to(fx, fy);
                ctx.stroke();
                ctx.save();
                let _ = ctx.translate(fx, fy);
                let _ = ctx.scale(s, s);
                ctx.set_fill_style_str(&format!("rgba({r}, {g}, {b}, {:.3})", fade));
                ctx.set_font("700 17px -apple-system, sans-serif");
                ctx.set_text_align("center");
                ctx.set_text_baseline("middle");
                let _ = ctx.fill_text(&glyph, 0.0, 0.0);
                ctx.restore();
            }
            _ => {}
        }
    }

    ctx.restore();
    Ok(true)
}
