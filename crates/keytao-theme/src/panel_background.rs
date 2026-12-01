//! Shared by the Windows and Linux raster panels, which both use tiny-skia.

use keytao_theme::{PanelMaterial, RgbaColor};
use std::{
    fs,
    io::Read,
    path::{Path as FilePath, PathBuf},
    time::{Duration, Instant, SystemTime},
};
use tiny_skia::*;

#[derive(Default)]
pub(super) struct PanelBackground {
    id: String,
    stamp: Option<(u64, SystemTime)>,
    checked: Option<Instant>,
    image: Option<Pixmap>,
}

impl PanelBackground {
    #[allow(clippy::too_many_arguments)]
    pub(super) fn draw(
        &mut self,
        pm: &mut Pixmap,
        id: Option<&str>,
        radius: f32,
        fill: RgbaColor,
        border: RgbaColor,
        border_width: f32,
        image_scale: Option<f32>,
        material: PanelMaterial,
    ) {
        let width = pm.width() as f32;
        let height = pm.height() as f32;
        let image = self.image(id, keytao_theme::default_user_theme_path);
        draw_surface(
            pm,
            0.5,
            0.5,
            width - 1.0,
            height - 1.0,
            radius,
            fill,
            border,
            border_width,
            image.map(|image| (image, image_scale)),
            material,
        );
    }

    fn image(
        &mut self,
        id: Option<&str>,
        theme_path: impl FnOnce() -> Option<PathBuf>,
    ) -> Option<&Pixmap> {
        let Some(id) = id.filter(|id| keytao_theme::is_theme_background_id(id)) else {
            if !self.id.is_empty() {
                *self = Self::default();
            }
            return None;
        };
        let changed = self.id != id;
        if changed
            || self
                .checked
                .is_none_or(|checked| checked.elapsed() >= Duration::from_secs(2))
        {
            let path = theme_path()?
                .with_file_name("theme-backgrounds")
                .join(format!("{id}.png"));
            let stamp = fs::symlink_metadata(&path)
                .ok()
                .filter(|m| m.is_file())
                .and_then(|m| Some((m.len(), m.modified().ok()?)));
            if changed || stamp != self.stamp {
                self.image = stamp.and_then(|(len, _)| load_png(&path, len));
                self.stamp = stamp;
                self.id = id.to_owned();
            }
            self.checked = Some(Instant::now());
        }
        self.image.as_ref()
    }
}

fn load_png(path: &FilePath, len: u64) -> Option<Pixmap> {
    const MAX_BYTES: u64 = 16 * 1024 * 1024;
    if !(24..=MAX_BYTES).contains(&len) {
        return None;
    }
    let mut bytes = Vec::with_capacity(len as usize);
    fs::File::open(path)
        .ok()?
        .take(MAX_BYTES + 1)
        .read_to_end(&mut bytes)
        .ok()?;
    if bytes.len() as u64 != len || bytes.get(..16)? != b"\x89PNG\r\n\x1a\n\0\0\0\rIHDR" {
        return None;
    }
    let width = u32::from_be_bytes(bytes[16..20].try_into().ok()?);
    let height = u32::from_be_bytes(bytes[20..24].try_into().ok()?);
    if !(1..=1600).contains(&width) || !(1..=1600).contains(&height) {
        return None;
    }
    Pixmap::decode_png(&bytes).ok()
}

#[allow(clippy::too_many_arguments)]
pub(super) fn draw_rounded_rect(
    pm: &mut Pixmap,
    x: f32,
    y: f32,
    width: f32,
    height: f32,
    radius: f32,
    fill: RgbaColor,
    border: RgbaColor,
    border_width: f32,
) {
    draw_surface(
        pm,
        x,
        y,
        width,
        height,
        radius,
        fill,
        border,
        border_width,
        None,
        PanelMaterial::Flat,
    );
}

#[allow(clippy::too_many_arguments)]
fn draw_surface(
    pm: &mut Pixmap,
    x: f32,
    y: f32,
    width: f32,
    height: f32,
    radius: f32,
    fill: RgbaColor,
    border: RgbaColor,
    border_width: f32,
    image: Option<(&Pixmap, Option<f32>)>,
    material: PanelMaterial,
) {
    let stroke_width = if border_width > 0.0 && border.alpha > 0 {
        border_width
    } else {
        0.0
    };
    let stroke_inset = ((stroke_width - 1.0) * 0.5).max(0.0);
    let path_x = x + stroke_inset;
    let path_y = y + stroke_inset;
    let path_width = (width - stroke_inset * 2.0).max(1.0);
    let path_height = (height - stroke_inset * 2.0).max(1.0);
    let path_radius = (radius - stroke_inset).max(0.0);
    let Some(path) = rounded_rect_path(path_x, path_y, path_width, path_height, path_radius) else {
        return;
    };
    let mut paint = Paint::default();
    paint.anti_alias = true;
    if fill.alpha > 0 {
        if let Some((image, scale)) = image {
            let scale = scale.unwrap_or_else(|| {
                (path_width / image.width() as f32).max(path_height / image.height() as f32)
            });
            let tx = path_x + (path_width - image.width() as f32 * scale) / 2.0;
            let ty = path_y + (path_height - image.height() as f32 * scale) / 2.0;
            paint.shader = Pattern::new(
                image.as_ref(),
                SpreadMode::Pad,
                FilterQuality::Bilinear,
                f32::from(fill.alpha) / 255.0,
                Transform::from_row(scale, 0.0, 0.0, scale, tx, ty),
            );
        } else {
            paint.set_color(tiny_color(fill));
        }
        pm.fill_path(
            &path,
            &paint,
            FillRule::Winding,
            Transform::identity(),
            None,
        );
        if material != PanelMaterial::Flat {
            let (highlight, end) = match material {
                PanelMaterial::Liquid => (58, 0.36),
                _ => (27, 0.8),
            };
            if let Some(gradient) = LinearGradient::new(
                Point::from_xy(path_x, path_y),
                Point::from_xy(path_x, path_y + path_height),
                vec![
                    GradientStop::new(0.0, Color::from_rgba8(255, 255, 255, highlight)),
                    GradientStop::new(end, Color::TRANSPARENT),
                    GradientStop::new(1.0, Color::TRANSPARENT),
                ],
                SpreadMode::Pad,
                Transform::identity(),
            ) {
                paint.shader = gradient;
                paint.blend_mode = BlendMode::SourceAtop;
                pm.fill_path(&path, &paint, FillRule::Winding, Transform::identity(), None);
                paint.blend_mode = BlendMode::SourceOver;
            }
        }
    }
    if stroke_width > 0.0 {
        paint.set_color(tiny_color(border));
        let mut stroke = Stroke::default();
        stroke.width = stroke_width;
        pm.stroke_path(&path, &paint, &stroke, Transform::identity(), None);
    }
}

fn tiny_color(color: RgbaColor) -> Color {
    Color::from_rgba8(color.red, color.green, color.blue, color.alpha)
}

fn rounded_rect_path(x: f32, y: f32, w: f32, h: f32, r: f32) -> Option<Path> {
    let r = r.min(w * 0.5).min(h * 0.5);
    let k = r * 0.5523;
    let mut pb = PathBuilder::new();
    pb.move_to(x + r, y);
    pb.line_to(x + w - r, y);
    pb.cubic_to(x + w - r + k, y, x + w, y + r - k, x + w, y + r);
    pb.line_to(x + w, y + h - r);
    pb.cubic_to(x + w, y + h - r + k, x + w - r + k, y + h, x + w - r, y + h);
    pb.line_to(x + r, y + h);
    pb.cubic_to(x + r - k, y + h, x, y + h - r + k, x, y + h - r);
    pb.line_to(x, y + r);
    pb.cubic_to(x, y + r - k, x + r - k, y, x + r, y);
    pb.close();
    pb.finish()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn aspect_fill_crops_the_center_and_composites_highlight_alpha() {
        let mut source = Pixmap::new(6, 2).unwrap();
        source.fill(Color::from_rgba8(0, 0, 255, 255));
        for y in 0..2 {
            for x in 2..4 {
                source.pixels_mut()[y * 6 + x] =
                    PremultipliedColorU8::from_rgba(255, 0, 0, 255).unwrap();
            }
        }
        let transparent = RgbaColor {
            red: 0,
            green: 0,
            blue: 0,
            alpha: 0,
        };
        let tint = RgbaColor {
            green: 255,
            alpha: 128,
            ..transparent
        };
        let mut panel = Pixmap::new(2, 2).unwrap();
        draw_surface(
            &mut panel,
            0.0,
            0.0,
            2.0,
            2.0,
            0.0,
            tint,
            transparent,
            0.0,
            Some((&source, None)),
            PanelMaterial::Flat,
        );
        let image = panel.pixel(0, 0).unwrap();
        assert_eq!(
            (image.red(), image.green(), image.blue(), image.alpha()),
            (128, 0, 0, 128)
        );
        draw_rounded_rect(&mut panel, 0.0, 0.0, 2.0, 2.0, 0.0, tint, transparent, 0.0);
        let selected = panel.pixel(0, 0).unwrap();
        assert_eq!(
            (
                selected.red(),
                selected.green(),
                selected.blue(),
                selected.alpha()
            ),
            (64, 128, 0, 192)
        );
    }

    #[test]
    fn center_crop_preserves_image_scale_when_the_hint_width_changes() {
        let mut source = Pixmap::new(12, 6).unwrap();
        source.fill(Color::from_rgba8(0, 0, 255, 255));
        for y in 0..6 {
            for x in 5..7 {
                source.pixels_mut()[y * 12 + x] =
                    PremultipliedColorU8::from_rgba(255, 0, 0, 255).unwrap();
            }
        }
        let fill = RgbaColor {
            red: 0,
            green: 0,
            blue: 0,
            alpha: 255,
        };
        for width in [4, 8] {
            let mut hint = Pixmap::new(width, 2).unwrap();
            draw_surface(
                &mut hint, 0.0, 0.0, width as f32, 2.0, 0.0, fill, fill, 0.0,
                Some((&source, Some(1.0))),
                PanelMaterial::Flat,
            );
            let colors: Vec<_> = (0..width).map(|x| hint.pixel(x, 0).unwrap().red()).collect();
            assert_eq!(&colors[width as usize / 2 - 1..width as usize / 2 + 1], &[255, 255]);
            assert_eq!(colors.iter().filter(|byte| **byte != 0).count(), 2);
        }
    }

    #[test]
    fn material_highlight_preserves_opacity_and_stays_inside_the_surface() {
        let fill = RgbaColor { red: 20, green: 40, blue: 60, alpha: 128 };
        let mut panel = Pixmap::new(40, 40).unwrap();
        PanelBackground::default().draw(&mut panel, None, 10.0, fill, fill, 0.0, None, PanelMaterial::Liquid);
        let highlight = panel.pixel(20, 3).unwrap();
        let base = panel.pixel(20, 30).unwrap();
        assert_eq!((highlight.alpha(), base.alpha()), (128, 128));
        assert!(highlight.red() > base.red());
        assert_eq!(panel.pixel(0, 0).unwrap().alpha(), 0);
    }
}
