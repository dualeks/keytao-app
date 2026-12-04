//! Canvas 2D surfaces for KeyTao Exact App.
//!
//! - `stageDots(dark: bool, accent: string)`: studio dot-matrix backdrop with subtle accent aura.
//! - `schemeKeycaps(name: string, accent: string, dark: bool)`: sculpted 3D dual keycap cluster.
//! - `miniKeycap(glyph: string, accent: string, dark: bool)`: crisp single 3D keycap icon badge.
//! - `kbTexture(pattern: string, color: string, scale: number)`: Canvas Engine v2 procedural keyboard background texture (`grain`, `dots`, `grid`, `scanlines`).

use exact_runner::{
    exact_canvas::{Context2d, DrawError, Frame},
    Value,
};
use std::f64::consts::TAU;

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
    let accent_fg = if relative_luminance(ar, ag, ab) > 0.48 {
        "#0f172a"
    } else {
        "#ffffff"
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
    let accent_fg = if relative_luminance(ar, ag, ab) > 0.48 {
        "#0f172a"
    } else {
        "#ffffff"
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
