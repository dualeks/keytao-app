//! Appearance, Theme Library, Theme DIY Editor, Real Background Images,
//! System Font Families, and Mobile Keyboard Layout Library runtime handlers.

use crate::core_runtime::{active_theme_name, load_ime_ui, pick_file_dialog, save_file_dialog, RuntimeState};
use crate::images::{active_schema_logo_uri, app_logo_uri, theme_background_uri};
use crate::palette::{
    default_qwerty_rows, extract_gradient_stops, fallback_theme_editor, format_css_linear_gradient,
    keyboard_preview_from_skin, keyboard_rows_from_slice, normalize_hint_align,
    press_effect_display_name, press_overlay_display_name, rgba_hex, texture_display_name,
    theme_editor_from_skin,
};
use crate::shapes::{
    ActionResult, CandidatePreviewModel, CandidatePreviewRow, KeyboardDocModel,
    KeyboardLibraryItem, KeyboardPreviewModel, KeyboardToolbarButtonModel, SystemFontItem,
    ThemeItem,
};
use keytao_theme::{EffectiveColorScheme, PanelMaterial, PanelOrientation, UiColorScheme};
use std::path::PathBuf;

fn active_mobile_layout(state: &RuntimeState) -> keytao_theme::mobile_layout::MobileLayout {
    let kb_path = state.host.keyboard_path();
    keytao_theme::resolve_keyboard_from_paths(Some(kb_path.as_path()), None)
        .or_else(|_| keytao_theme::resolve_keyboard_from_paths(None, None))
        .expect("bundled default keyboard layout must resolve")
}

pub(crate) fn load_themes(state: &RuntimeState) -> Vec<ThemeItem> {
    let theme_path = state.host.theme_path();
    let root = &state.host.root;
    let list = if state.host.uses_default_root() {
        keytao_app_core::theme_library::get_theme_library(state.host.clone()).unwrap_or_default()
    } else {
        keytao_theme::theme_store::list_themes(&theme_path).unwrap_or_default()
    };
    let hidden_dir = theme_path.with_file_name("themes").join(".hidden-presets");

    list.into_iter()
        .map(|t| {
            let meta = extract_theme_meta(&theme_path, root, &t.id, &t.category, t.built_in);
            let hidden = t.built_in
                && !t.current
                && std::fs::symlink_metadata(hidden_dir.join(&t.id))
                    .is_ok_and(|m| m.is_file());
            ThemeItem {
                id: t.id,
                name: t.name,
                category: t.category,
                active: t.current,
                built_in: t.built_in,
                hidden,
                press_effect: meta.press_effect,
                texture_label: meta.texture_label,
                light_bg: t.light.background,
                light_gradient: meta.light_gradient,
                light_fg: t.light.foreground,
                light_accent: t.light.accent,
                dark_bg: t.dark.background,
                dark_gradient: meta.dark_gradient,
                dark_fg: t.dark.foreground,
                dark_accent: t.dark.accent,
                bg_image_uri: meta.bg_image_uri,
            }
        })
        .collect()
}

struct ThemeCardMeta {
    bg_image_uri: String,
    press_effect: String,
    texture_label: String,
    light_gradient: String,
    dark_gradient: String,
}

fn extract_theme_meta(
    theme_path: &PathBuf,
    root: &std::path::Path,
    id: &str,
    category: &str,
    built_in: bool,
) -> ThemeCardMeta {
    let empty = ThemeCardMeta {
        bg_image_uri: String::new(),
        press_effect: String::new(),
        texture_label: String::new(),
        light_gradient: "none".into(),
        dark_gradient: "none".into(),
    };
    let Ok(exported) = keytao_theme::theme_store::export_theme(theme_path, id) else {
        return empty;
    };
    let Ok(json) = serde_json::from_str::<serde_json::Value>(&exported.json) else {
        return empty;
    };
    let bg_image_uri = if category == "image" || !built_in {
        json.pointer("/pc/panel/backgroundImage")
            .or_else(|| json.pointer("/mobile/keyboard/backgroundImage"))
            .or_else(|| json.pointer("/light/pc/panel/backgroundImage"))
            .or_else(|| json.pointer("/dark/pc/panel/backgroundImage"))
            .and_then(|v| v.as_str())
            .filter(|s| !s.trim().is_empty())
            .map(|bg_id| theme_background_uri(root, bg_id, 280))
            .unwrap_or_default()
    } else {
        String::new()
    };
    let press_raw = json
        .pointer("/mobile/keyboard/key/pressEffect")
        .or_else(|| json.pointer("/dark/mobile/keyboard/key/pressEffect"))
        .or_else(|| json.pointer("/light/mobile/keyboard/key/pressEffect"))
        .and_then(|v| v.as_str())
        .unwrap_or("");
    let overlay_raw = json
        .pointer("/mobile/keyboard/key/pressOverlay")
        .or_else(|| json.pointer("/mobile/keyboard/keyTypes/enter/pressOverlay"))
        .or_else(|| json.pointer("/dark/mobile/keyboard/key/pressOverlay"))
        .or_else(|| json.pointer("/light/mobile/keyboard/key/pressOverlay"))
        .and_then(|v| v.as_str())
        .unwrap_or("");
    let press_effect = {
        let body = if press_raw == "sink" { "" } else { press_effect_display_name(press_raw) };
        let over = press_overlay_display_name(overlay_raw);
        match (body.is_empty(), over.is_empty()) {
            (false, false) => format!("{body}·{over}"),
            (false, true) => body.to_string(),
            (true, false) => over.to_string(),
            (true, true) => {
                let has_highlight = json.pointer("/mobile/keyboard/key/highlightColor").is_some()
                    || json.pointer("/dark/mobile/keyboard/key/highlightColor").is_some();
                if has_highlight && id == "keytao.softui" {
                    "新拟态".into()
                } else {
                    String::new()
                }
            }
        }
    };
    let tex_raw = json
        .pointer("/mobile/keyboard/backgroundTexture")
        .or_else(|| json.pointer("/dark/mobile/keyboard/backgroundTexture"))
        .or_else(|| json.pointer("/light/mobile/keyboard/backgroundTexture"))
        .and_then(|v| v.as_str())
        .unwrap_or("");
    let texture_label = texture_display_name(tex_raw).to_string();

    let base_angle = json
        .pointer("/mobile/keyboard/backgroundGradientAngle")
        .and_then(|v| v.as_f64())
        .unwrap_or(180.0);
    let light_angle = json
        .pointer("/light/mobile/keyboard/backgroundGradientAngle")
        .and_then(|v| v.as_f64())
        .unwrap_or(base_angle);
    let dark_angle = json
        .pointer("/dark/mobile/keyboard/backgroundGradientAngle")
        .and_then(|v| v.as_f64())
        .unwrap_or(base_angle);
    let light_stops = {
        let s = extract_gradient_stops(json.pointer("/light/mobile/keyboard/backgroundGradient"));
        if s.is_empty() {
            extract_gradient_stops(json.pointer("/mobile/keyboard/backgroundGradient"))
        } else {
            s
        }
    };
    let dark_stops = {
        let s = extract_gradient_stops(json.pointer("/dark/mobile/keyboard/backgroundGradient"));
        if s.is_empty() {
            extract_gradient_stops(json.pointer("/mobile/keyboard/backgroundGradient"))
        } else {
            s
        }
    };
    let light_gradient = format_css_linear_gradient(&light_stops, light_angle);
    let dark_gradient = format_css_linear_gradient(&dark_stops, dark_angle);

    ThemeCardMeta {
        bg_image_uri,
        press_effect,
        texture_label,
        light_gradient,
        dark_gradient,
    }
}

pub(crate) fn load_candidate_preview(
    state: &RuntimeState,
    dark: bool,
    orientation: &str,
    font_size: f64,
    corner_radius: f64,
    query: &str,
    scheme_name: &str,
) -> CandidatePreviewModel {
    let ui = load_ime_ui(state);
    let skin_name = active_theme_name(state);
    let root = &state.host.root;
    let effective_font = if font_size >= 10.0 {
        font_size as f32
    } else {
        ui.font_size as f32
    };
    let effective_radius = if corner_radius >= 0.0 {
        Some(corner_radius as f32)
    } else {
        Some(ui.corner_radius as f32)
    };
    let color_scheme = if dark {
        UiColorScheme::Dark
    } else {
        UiColorScheme::Light
    };
    let system_scheme = if dark {
        EffectiveColorScheme::Dark
    } else {
        EffectiveColorScheme::Light
    };

    let user_theme_path = state.host.theme_path();
    let resolved = keytao_theme::resolve_candidate_panel_preview_from_paths(
        keytao_theme::default_bundled_theme_path().as_deref(),
        Some(user_theme_path.as_path()),
        system_scheme,
        color_scheme,
        &ui.accent_color,
        effective_font,
        effective_radius,
        &ui.background_color,
    );

    let vertical = if orientation.is_empty() {
        ui.orientation == "vertical"
    } else {
        orientation == "vertical"
    };

    let layout = active_mobile_layout(state);
    let logo_uri = {
        let active = active_schema_logo_uri(root);
        if active.is_empty() {
            app_logo_uri()
        } else {
            active
        }
    };

    let trimmed = query.trim();
    let (preedit, items) = if !trimmed.is_empty() {
        let tokens: Vec<&str> = trimmed.split_whitespace().collect();
        let rows: Vec<CandidatePreviewRow> = if tokens.len() >= 2 {
            tokens
                .iter()
                .enumerate()
                .take(6)
                .map(|(idx, word)| CandidatePreviewRow {
                    index: format!("{}.", idx + 1),
                    text: (*word).to_string(),
                    comment: if idx == 0 { "自定义".into() } else { String::new() },
                    selected: idx == 0,
                })
                .collect()
        } else {
            vec![
                CandidatePreviewRow {
                    index: "1.".into(),
                    text: trimmed.to_string(),
                    comment: "首选".into(),
                    selected: true,
                },
                CandidatePreviewRow {
                    index: "2.".into(),
                    text: format!("{trimmed}输入"),
                    comment: "键道".into(),
                    selected: false,
                },
                CandidatePreviewRow {
                    index: "3.".into(),
                    text: format!("{trimmed}方案"),
                    comment: String::new(),
                    selected: false,
                },
                CandidatePreviewRow {
                    index: "4.".into(),
                    text: "键道输入法".into(),
                    comment: String::new(),
                    selected: false,
                },
            ]
        };
        (trimmed.to_string(), rows)
    } else {
        (
            "jm dk".into(),
            vec![
                CandidatePreviewRow {
                    index: "1.".into(),
                    text: "键道".into(),
                    comment: "jm".into(),
                    selected: true,
                },
                CandidatePreviewRow {
                    index: "2.".into(),
                    text: "键盘".into(),
                    comment: "jp".into(),
                    selected: false,
                },
                CandidatePreviewRow {
                    index: "3.".into(),
                    text: "简便".into(),
                    comment: String::new(),
                    selected: false,
                },
                CandidatePreviewRow {
                    index: "4.".into(),
                    text: "坚固".into(),
                    comment: String::new(),
                    selected: false,
                },
                CandidatePreviewRow {
                    index: "5.".into(),
                    text: "箭头".into(),
                    comment: String::new(),
                    selected: false,
                },
            ],
        )
    };

    match resolved {
        Ok(theme) => {
            let panel_bg_image_uri = theme
                .panel
                .background_image
                .as_deref()
                .map(|id| theme_background_uri(root, id, 720))
                .unwrap_or_default();
            let kb_bg_image_id = theme
                .mobile
                .pointer("/keyboard/backgroundImage")
                .and_then(|v| v.as_str())
                .or(theme.panel.background_image.as_deref());
            let kb_bg_image_uri = kb_bg_image_id
                .map(|id| theme_background_uri(root, id, 640))
                .unwrap_or_default();
            let panel_material = match theme.panel.material {
                PanelMaterial::Flat => "flat",
                PanelMaterial::Frosted => "frosted",
                PanelMaterial::Liquid => "liquid",
            }
            .to_string();
            let font_family = theme
                .font
                .effective_family
                .clone()
                .or_else(|| theme.font.family.clone())
                .unwrap_or_default();

            let keyboard = keyboard_preview_from_skin(
                &theme,
                dark,
                scheme_name,
                &skin_name,
                kb_bg_image_uri,
                logo_uri,
                &layout,
            );
            let (active_id, active_builtin) = keytao_theme::theme_store::list_themes(&user_theme_path)
                .ok()
                .and_then(|list| list.into_iter().find(|t| t.current).map(|t| (t.id, t.built_in)))
                .unwrap_or_else(|| ("keytao.default".into(), true));
            let source_json = keytao_theme::theme_store::export_theme(&user_theme_path, &active_id)
                .ok()
                .and_then(|exp| serde_json::from_str::<serde_json::Value>(&exp.json).ok());
            let editor = theme_editor_from_skin(
                &theme,
                source_json.as_ref(),
                active_id,
                active_builtin,
                dark,
            );

            let scaled = keytao_theme::scaled_candidate_panel(&theme);
            CandidatePreviewModel {
                panel_bg: rgba_hex(scaled.panel.background),
                panel_bg_image_uri,
                panel_material,
                font_family,
                panel_border: rgba_hex(scaled.panel.border_color),
                panel_border_width: scaled.panel.border_width as f64,
                panel_radius: scaled.panel.corner_radius as f64,
                panel_padding_x: scaled.panel.padding_x as f64,
                panel_padding_y: scaled.panel.padding_y as f64,
                panel_gap: scaled.panel.gap as f64,
                vertical,
                font_size: scaled.font.size as f64,
                label_size: scaled.font.label_size as f64,
                comment_size: scaled.font.comment_size as f64,
                preedit_size: scaled.font.preedit_size as f64,
                preedit,
                preedit_color: rgba_hex(scaled.candidate.foreground),
                cand_bg: rgba_hex(scaled.candidate.background),
                cand_fg: rgba_hex(scaled.candidate.foreground),
                cand_label_color: rgba_hex(scaled.candidate.label_color),
                cand_comment_color: rgba_hex(scaled.candidate.comment_color),
                sel_bg: rgba_hex(scaled.candidate.selected_background),
                sel_fg: rgba_hex(scaled.candidate.selected_foreground),
                sel_label_color: rgba_hex(scaled.candidate.selected_label_color),
                sel_comment_color: rgba_hex(scaled.candidate.selected_comment_color),
                sel_indicator_color: scaled
                    .candidate
                    .selected_indicator_color
                    .map(rgba_hex)
                    .unwrap_or_default(),
                cand_radius: scaled.candidate.corner_radius as f64,
                cand_padding_x: scaled.candidate.padding_x as f64,
                cand_padding_y: scaled.candidate.padding_y as f64,
                cand_inline_gap: scaled.candidate.inline_gap as f64,
                separator_visible: scaled.candidate.separator_visible,
                separator_color: rgba_hex(scaled.candidate.separator_color),
                mode_bg: rgba_hex(scaled.mode_hint.background),
                mode_fg: rgba_hex(scaled.mode_hint.foreground),
                mode_border: rgba_hex(scaled.mode_hint.border_color),
                mode_text: if scaled.mode_hint.chinese_text.is_empty() {
                    "中".into()
                } else {
                    scaled.mode_hint.chinese_text
                },
                mode_english_text: if scaled.mode_hint.english_text.is_empty() {
                    "英".into()
                } else {
                    scaled.mode_hint.english_text
                },
                mode_font_size: scaled.mode_hint.font_size as f64,
                mode_width: scaled.mode_hint.width as f64,
                mode_height: scaled.mode_hint.height as f64,
                mode_radius: scaled.mode_hint.corner_radius as f64,
                items,
                keyboard,
                editor,
            }
        }
        Err(_) => {
            let space = if scheme_name.is_empty() {
                "键道".to_string()
            } else {
                scheme_name.to_string()
            };
            CandidatePreviewModel {
                panel_bg: if dark { "#1E222BFF" } else { "#FFFFFFFF" }.into(),
                panel_bg_image_uri: String::new(),
                panel_material: "flat".into(),
                font_family: String::new(),
                panel_border: if dark { "#334155FF" } else { "#E2E8F0FF" }.into(),
                panel_border_width: 1.0,
                panel_radius: 13.0,
                panel_padding_x: 8.0,
                panel_padding_y: 8.0,
                panel_gap: 3.0,
                vertical,
                font_size: effective_font as f64,
                label_size: (effective_font * 13.0 / 17.0) as f64,
                comment_size: (effective_font * 14.0 / 17.0) as f64,
                preedit_size: (effective_font * 13.0 / 17.0) as f64,
                preedit,
                preedit_color: if dark { "#E2E8F0FF" } else { "#1E293BFF" }.into(),
                cand_bg: "#00000000".into(),
                cand_fg: if dark { "#F1F5F9FF" } else { "#0F172AFF" }.into(),
                cand_label_color: if dark { "#94A3B8FF" } else { "#64748BFF" }.into(),
                cand_comment_color: if dark { "#64748BFF" } else { "#94A3B8FF" }.into(),
                sel_bg: "#2563EBFF".into(),
                sel_fg: "#FFFFFFFF".into(),
                sel_label_color: "#DBEAFEFF".into(),
                sel_comment_color: "#BFDBFEFF".into(),
                sel_indicator_color: "#60A5FAFF".into(),
                cand_radius: 9.0,
                cand_padding_x: 8.0,
                cand_padding_y: 4.0,
                cand_inline_gap: 3.0,
                separator_visible: false,
                separator_color: "#00000000".into(),
                mode_bg: if dark { "#1E222BFF" } else { "#FFFFFFFF" }.into(),
                mode_fg: if dark { "#F8FAFCFF" } else { "#0F172AFF" }.into(),
                mode_border: if dark { "#334155FF" } else { "#CBD5E1FF" }.into(),
                mode_text: "中".into(),
                mode_english_text: "英".into(),
                mode_font_size: 18.0,
                mode_width: 38.0,
                mode_height: 30.0,
                mode_radius: 11.0,
                items,
                keyboard: KeyboardPreviewModel {
                    kb_bg: if dark { "#181c24ff" } else { "#d4d8e1ff" }.into(),
                    kb_bg_gradient: "none".into(),
                    kb_bg_gradient_end: String::new(),
                    kb_border: if dark { "#2c3340ff" } else { "#c2c7d1ff" }.into(),
                    kb_bg_image_uri: String::new(),
                    kb_texture: String::new(),
                    kb_texture_color: String::new(),
                    kb_texture_scale: 1.0,
                    kb_texture_label: String::new(),
                    toolbar_bg: if dark { "#1e232dff" } else { "#e7eaf0ff" }.into(),
                    toolbar_fg: if dark { "#94a3b8ff" } else { "#475569ff" }.into(),
                    toolbar_accent: "#2563ebff".into(),
                    cand_bar_bg: if dark { "#1e232dff" } else { "#eef1f6ff" }.into(),
                    cand_sel_bg: "#2563ebff".into(),
                    cand_sel_fg: "#ffffffff".into(),
                    cand_fg: if dark { "#f1f5f9ff" } else { "#0f172aff" }.into(),
                    key_bg: if dark { "#2b313eff" } else { "#ffffffff" }.into(),
                    key_fg: if dark { "#f8fafcff" } else { "#0f172aff" }.into(),
                    key_hint_fg: if dark { "#64748bff" } else { "#94a3b8ff" }.into(),
                    key_border: if dark { "#3b4354ff" } else { "#cbd5e1ff" }.into(),
                    key_shadow: if dark { "#00000066" } else { "#0f172a28" }.into(),
                    key_shadow_blur: 1.5,
                    key_shadow_offset_x: 0.0,
                    key_shadow_offset_y: 1.0,
                    key_radius: 7.0,
                    press_effect_label: String::new(),
                    press_overlay_label: String::new(),
                    press_neighbors_label: String::new(),
                    has_highlight_layer: false,
                    has_key_gradients: false,
                    has_row_or_id_selectors: false,
                    action_bg: if dark { "#212633ff" } else { "#bcc3d0ff" }.into(),
                    action_fg: if dark { "#e2e8f0ff" } else { "#1e293bff" }.into(),
                    primary_bg: "#2563ebff".into(),
                    primary_fg: "#ffffffff".into(),
                    space_label: space.clone(),
                    skin_name,
                    layout_name: "标准 26 键".into(),
                    logo_uri,
                    hint_align: "left".into(),
                    bottom_hint_align: "right".into(),
                    rows: default_qwerty_rows(&space, None, "#2563ebff", dark),
                    ascii_rows: default_qwerty_rows(&space, None, "#2563ebff", dark),
                    number_rows: Vec::new(),
                    symbol_rows: Vec::new(),
                },
                editor: fallback_theme_editor(dark),
            }
        }
    }
}

pub(crate) fn load_keyboards(state: &RuntimeState, current_schema_id: &str) -> Vec<KeyboardLibraryItem> {
    let kb_path = state.host.keyboard_path();
    let list = if state.host.uses_default_root() {
        keytao_app_core::keyboard_library::get_keyboard_library(state.host.clone())
            .unwrap_or_default()
    } else {
        keytao_theme::keyboard_store::list_keyboards(&kb_path).unwrap_or_default()
    };
    let recommended_id = if state.host.uses_default_root() && !current_schema_id.trim().is_empty() {
        keytao_app_core::keyboard_library::recommended_keyboard_for_schema(
            state.host.clone(),
            current_schema_id,
        )
        .ok()
        .flatten()
        .map(|k| k.id)
    } else {
        None
    };

    list.into_iter()
        .map(|k| {
            let row_count = serde_json::from_str::<serde_json::Value>(&k.preview_layout_json)
                .ok()
                .and_then(|v| v.get("rows").and_then(|r| r.as_array()).map(|a| a.len()))
                .unwrap_or(4);
            let recommended = recommended_id.as_deref() == Some(k.id.as_str())
                || (!current_schema_id.is_empty()
                    && k.recommended_schemas
                        .iter()
                        .any(|s| s == current_schema_id));
            KeyboardLibraryItem {
                id: k.id,
                name: k.name,
                description: k.description.unwrap_or_default(),
                built_in: k.built_in,
                active: k.current,
                has_mnemonics: k.has_mnemonics,
                recommended,
                row_count: row_count as f64,
            }
        })
        .collect()
}

pub(crate) async fn load_system_fonts() -> Vec<SystemFontItem> {
    tokio::task::spawn_blocking(|| {
        let mut items = vec![SystemFontItem {
            family: String::new(),
            display_name: "跟随系统默认字体".into(),
        }];
        if let Ok(list) = keytao_app_core::system_fonts::list_system_font_families() {
            for f in list.into_iter().take(120) {
                items.push(SystemFontItem {
                    family: f.family,
                    display_name: f.display_name,
                });
            }
        }
        items
    })
    .await
    .unwrap_or_default()
}

// ---------------------------------------------------------------------------
// Mutations
// ---------------------------------------------------------------------------

pub(crate) fn set_orientation(state: &RuntimeState, orientation: &str) -> ActionResult {
    if !state.host.uses_default_root() {
        return ActionResult {
            ok: false,
            message: "自定义测试目录跳过全局外观写入".into(),
        };
    }
    let Ok(cur) = keytao_app_core::ime_settings::get_ime_ui_settings() else {
        return ActionResult {
            ok: false,
            message: "读取当前外观配置失败".into(),
        };
    };
    let next_orientation = if orientation == "vertical" {
        PanelOrientation::Vertical
    } else {
        PanelOrientation::Horizontal
    };
    match keytao_app_core::ime_settings::set_ime_ui_settings(
        cur.color_scheme,
        next_orientation,
        cur.accent_color_override,
        cur.font_size,
        cur.corner_radius,
        cur.background_color,
        Some(4),
    ) {
        Ok(_) => ActionResult {
            ok: true,
            message: format!(
                "候选框已切换为{}",
                if orientation == "vertical" { "竖排" } else { "横排" }
            ),
        },
        Err(err) => ActionResult {
            ok: false,
            message: format!("更新排列方向失败：{err}"),
        },
    }
}

pub(crate) fn set_color_scheme(state: &RuntimeState, scheme: &str) -> ActionResult {
    if !state.host.uses_default_root() {
        return ActionResult {
            ok: false,
            message: "自定义测试目录跳过全局外观写入".into(),
        };
    }
    let Ok(cur) = keytao_app_core::ime_settings::get_ime_ui_settings() else {
        return ActionResult {
            ok: false,
            message: "读取当前外观配置失败".into(),
        };
    };
    let next = match scheme {
        "light" => UiColorScheme::Light,
        "dark" => UiColorScheme::Dark,
        _ => UiColorScheme::Auto,
    };
    match keytao_app_core::ime_settings::set_ime_ui_settings(
        next,
        cur.orientation,
        cur.accent_color_override,
        cur.font_size,
        cur.corner_radius,
        cur.background_color,
        None,
    ) {
        Ok(_) => ActionResult {
            ok: true,
            message: format!("输入法配色模式已切换为 {scheme}"),
        },
        Err(err) => ActionResult {
            ok: false,
            message: format!("更新配色模式失败：{err}"),
        },
    }
}

pub(crate) fn set_font_size(state: &RuntimeState, size: f64) -> ActionResult {
    if !state.host.uses_default_root() {
        return ActionResult {
            ok: false,
            message: "自定义测试目录跳过全局外观写入".into(),
        };
    }
    let Ok(cur) = keytao_app_core::ime_settings::get_ime_ui_settings() else {
        return ActionResult {
            ok: false,
            message: "读取当前外观配置失败".into(),
        };
    };
    let clamped = (size as f32).clamp(10.0, 36.0);
    match keytao_app_core::ime_settings::set_ime_ui_settings(
        cur.color_scheme,
        cur.orientation,
        cur.accent_color_override,
        clamped,
        cur.corner_radius,
        cur.background_color,
        Some(8),
    ) {
        Ok(_) => ActionResult {
            ok: true,
            message: format!("候选字号已设为 {:.0} pt", clamped),
        },
        Err(err) => ActionResult {
            ok: false,
            message: format!("设置字号失败：{err}"),
        },
    }
}

pub(crate) fn set_corner_radius(state: &RuntimeState, radius: f64) -> ActionResult {
    if !state.host.uses_default_root() {
        return ActionResult {
            ok: false,
            message: "自定义测试目录跳过全局外观写入".into(),
        };
    }
    let Ok(cur) = keytao_app_core::ime_settings::get_ime_ui_settings() else {
        return ActionResult {
            ok: false,
            message: "读取当前外观配置失败".into(),
        };
    };
    let next = if radius < 0.0 {
        None
    } else {
        Some((radius as f32).clamp(0.0, 28.0))
    };
    match keytao_app_core::ime_settings::set_ime_ui_settings(
        cur.color_scheme,
        cur.orientation,
        cur.accent_color_override,
        cur.font_size,
        next,
        cur.background_color,
        Some(1),
    ) {
        Ok(_) => ActionResult {
            ok: true,
            message: match next {
                Some(r) => format!("圆角已设为 {:.0} px", r),
                None => "圆角已恢复主题默认".into(),
            },
        },
        Err(err) => ActionResult {
            ok: false,
            message: format!("设置圆角失败：{err}"),
        },
    }
}

pub(crate) fn set_accent_color(state: &RuntimeState, hex: &str) -> ActionResult {
    if !state.host.uses_default_root() {
        return ActionResult {
            ok: false,
            message: "自定义测试目录跳过全局外观写入".into(),
        };
    }
    let Ok(cur) = keytao_app_core::ime_settings::get_ime_ui_settings() else {
        return ActionResult {
            ok: false,
            message: "读取当前外观配置失败".into(),
        };
    };
    let trimmed = hex.trim();
    if trimmed.is_empty() {
        for tgt in ["light", "dark"] {
            let _ = keytao_app_core::theme_library::update_theme_editor(
                state.host.clone(),
                tgt,
                "common.accentColor",
                None,
            );
        }
        return ActionResult {
            ok: true,
            message: "强调色已恢复主题默认".into(),
        };
    }
    match keytao_app_core::ime_settings::set_ime_ui_settings(
        cur.color_scheme,
        cur.orientation,
        Some(trimmed.to_string()),
        cur.font_size,
        cur.corner_radius,
        cur.background_color,
        None,
    ) {
        Ok(_) => ActionResult {
            ok: true,
            message: format!("强调色已更新为 {trimmed}"),
        },
        Err(err) => ActionResult {
            ok: false,
            message: format!("设置强调色失败：{err}"),
        },
    }
}

pub(crate) fn set_background_color(state: &RuntimeState, hex: &str) -> ActionResult {
    if !state.host.uses_default_root() {
        return ActionResult {
            ok: false,
            message: "自定义测试目录跳过全局外观写入".into(),
        };
    }
    let Ok(cur) = keytao_app_core::ime_settings::get_ime_ui_settings() else {
        return ActionResult {
            ok: false,
            message: "读取当前外观配置失败".into(),
        };
    };
    let trimmed = hex.trim().to_string();
    match keytao_app_core::ime_settings::set_ime_ui_settings(
        cur.color_scheme,
        cur.orientation,
        cur.accent_color_override,
        cur.font_size,
        cur.corner_radius,
        trimmed.clone(),
        Some(2),
    ) {
        Ok(_) => ActionResult {
            ok: true,
            message: if trimmed.is_empty() {
                "自定义背景色已恢复默认".into()
            } else {
                format!("背景色已更新为 {trimmed}")
            },
        },
        Err(err) => ActionResult {
            ok: false,
            message: format!("设置背景色失败：{err}"),
        },
    }
}

pub(crate) fn update_theme_field(
    state: &RuntimeState,
    target: &str,
    path: &str,
    value_json: &str,
    label: &str,
) -> ActionResult {
    if !state.host.uses_default_root() {
        return ActionResult {
            ok: false,
            message: "自定义测试目录跳过全局主题编辑".into(),
        };
    }
    let norm_target = match target.trim() {
        "dark" => "dark",
        _ => "light",
    };
    let val = if value_json.trim().is_empty() || value_json.trim() == "null" {
        None
    } else {
        Some(value_json.trim())
    };
    match keytao_app_core::theme_library::update_theme_editor(
        state.host.clone(),
        norm_target,
        path,
        val,
    ) {
        Ok(_) => ActionResult {
            ok: true,
            message: format!("已更新{label}"),
        },
        Err(err) => ActionResult {
            ok: false,
            message: format!("更新{label}失败：{err}"),
        },
    }
}

pub(crate) fn apply_theme(state: &RuntimeState, id: &str) -> ActionResult {
    if !state.host.uses_default_root() {
        return ActionResult {
            ok: false,
            message: "自定义测试目录跳过全局主题应用".into(),
        };
    }
    match keytao_app_core::theme_library::apply_theme(state.host.clone(), id) {
        Ok(()) => ActionResult {
            ok: true,
            message: format!("已应用皮肤 {id}，App 配色与候选框/键盘已同步"),
        },
        Err(err) => ActionResult {
            ok: false,
            message: format!("应用主题失败：{err}"),
        },
    }
}

pub(crate) fn duplicate_theme(state: &RuntimeState, id: &str) -> ActionResult {
    if !state.host.uses_default_root() {
        return ActionResult {
            ok: false,
            message: "自定义测试目录跳过全局主题复制".into(),
        };
    }
    match keytao_app_core::theme_library::duplicate_theme(state.host.clone(), id) {
        Ok(new_id) => ActionResult {
            ok: true,
            message: format!("已复制主题为自定义副本 ({new_id})"),
        },
        Err(err) => ActionResult {
            ok: false,
            message: format!("复制主题失败：{err}"),
        },
    }
}

pub(crate) fn rename_theme(state: &RuntimeState, id: &str, new_name: &str) -> ActionResult {
    if !state.host.uses_default_root() {
        return ActionResult {
            ok: false,
            message: "自定义测试目录跳过全局主题重命名".into(),
        };
    }
    match keytao_app_core::theme_library::rename_theme(state.host.clone(), id, new_name.trim()) {
        Ok(()) => ActionResult {
            ok: true,
            message: format!("已将主题重命名为「{}」", new_name.trim()),
        },
        Err(err) => ActionResult {
            ok: false,
            message: format!("重命名主题失败：{err}"),
        },
    }
}

pub(crate) fn delete_theme(state: &RuntimeState, id: &str) -> ActionResult {
    if !state.host.uses_default_root() {
        return ActionResult {
            ok: false,
            message: "自定义测试目录跳过全局主题删除".into(),
        };
    }
    match keytao_app_core::theme_library::delete_theme(state.host.clone(), id) {
        Ok(()) => ActionResult {
            ok: true,
            message: format!("已删除自定义主题 {id}"),
        },
        Err(err) => ActionResult {
            ok: false,
            message: format!("删除主题失败：{err}"),
        },
    }
}

pub(crate) fn toggle_hidden_preset(state: &RuntimeState, id: &str, hide: bool) -> ActionResult {
    if !id.starts_with("keytao.") || id.contains('/') || id.contains('\\') || id.contains("..") {
        return ActionResult {
            ok: false,
            message: "仅支持隐藏或恢复内置预设主题".into(),
        };
    }
    let hidden_dir = state.host.theme_path().with_file_name("themes").join(".hidden-presets");
    let marker = hidden_dir.join(id);
    if hide {
        if let Err(err) = std::fs::create_dir_all(&hidden_dir) {
            return ActionResult {
                ok: false,
                message: format!("创建隐藏目录失败：{err}"),
            };
        }
        match std::fs::write(&marker, b"") {
            Ok(()) => ActionResult {
                ok: true,
                message: format!("已从快速切换列表隐藏预设 {id}"),
            },
            Err(err) => ActionResult {
                ok: false,
                message: format!("隐藏预设失败：{err}"),
            },
        }
    } else {
        match std::fs::remove_file(&marker) {
            Ok(()) => ActionResult {
                ok: true,
                message: format!("已恢复显示预设 {id}"),
            },
            Err(err) if err.kind() == std::io::ErrorKind::NotFound => ActionResult {
                ok: true,
                message: format!("预设 {id} 已处于显示状态"),
            },
            Err(err) => ActionResult {
                ok: false,
                message: format!("恢复预设失败：{err}"),
            },
        }
    }
}

pub(crate) fn restore_all_hidden_presets(state: &RuntimeState) -> ActionResult {
    let hidden_dir = state.host.theme_path().with_file_name("themes").join(".hidden-presets");
    let Ok(entries) = std::fs::read_dir(&hidden_dir) else {
        return ActionResult {
            ok: true,
            message: "当前没有已隐藏的内置预设".into(),
        };
    };
    let mut restored = 0usize;
    for entry in entries.flatten() {
        if entry.path().is_file() && std::fs::remove_file(entry.path()).is_ok() {
            restored += 1;
        }
    }
    ActionResult {
        ok: true,
        message: if restored > 0 {
            format!("已恢复显示全部 {restored} 个内置预设主题")
        } else {
            "当前没有已隐藏的内置预设".into()
        },
    }
}

pub(crate) fn export_theme(state: &RuntimeState, id: &str) -> ActionResult {
    if !state.host.uses_default_root() {
        return ActionResult {
            ok: false,
            message: "自定义测试目录不支持导出".into(),
        };
    }
    match keytao_app_core::theme_library::export_theme(state.host.clone(), id) {
        Ok(exp) => ActionResult {
            ok: true,
            message: exp.share_string,
        },
        Err(err) => ActionResult {
            ok: false,
            message: format!("导出主题失败：{err}"),
        },
    }
}

pub(crate) fn import_theme(state: &RuntimeState, text: &str, overwrite: bool) -> ActionResult {
    if !state.host.uses_default_root() {
        return ActionResult {
            ok: false,
            message: "自定义测试目录不支持导入".into(),
        };
    }
    match keytao_app_core::theme_library::import_theme(state.host.clone(), text.trim(), overwrite) {
        Ok(res) => ActionResult {
            ok: true,
            message: format!("已导入主题「{}」({})", res.name, res.disposition),
        },
        Err(err) => ActionResult {
            ok: false,
            message: format!("导入主题失败：{err}"),
        },
    }
}

pub(crate) fn apply_keyboard(state: &RuntimeState, id: &str) -> ActionResult {
    if !state.host.uses_default_root() {
        return ActionResult {
            ok: false,
            message: "自定义测试目录跳过键盘布局应用".into(),
        };
    }
    match keytao_app_core::keyboard_library::apply_keyboard(state.host.clone(), id) {
        Ok(kb) => ActionResult {
            ok: true,
            message: format!("已切换移动端键盘布局为「{}」", kb.name),
        },
        Err(err) => ActionResult {
            ok: false,
            message: format!("应用键盘布局失败：{err}"),
        },
    }
}

pub(crate) fn duplicate_keyboard(state: &RuntimeState, id: &str) -> ActionResult {
    if !state.host.uses_default_root() {
        return ActionResult {
            ok: false,
            message: "自定义测试目录跳过键盘布局复制".into(),
        };
    }
    match keytao_app_core::keyboard_library::duplicate_keyboard(state.host.clone(), id, None) {
        Ok(kb) => ActionResult {
            ok: true,
            message: format!("已复制键盘布局「{}」", kb.name),
        },
        Err(err) => ActionResult {
            ok: false,
            message: format!("复制键盘布局失败：{err}"),
        },
    }
}

pub(crate) fn rename_keyboard(state: &RuntimeState, id: &str, new_name: &str) -> ActionResult {
    if !state.host.uses_default_root() {
        return ActionResult {
            ok: false,
            message: "自定义测试目录跳过键盘重命名".into(),
        };
    }
    match keytao_app_core::keyboard_library::rename_keyboard(
        state.host.clone(),
        id,
        new_name.trim(),
    ) {
        Ok(kb) => ActionResult {
            ok: true,
            message: format!("已将键盘布局重命名为「{}」", kb.name),
        },
        Err(err) => ActionResult {
            ok: false,
            message: format!("重命名键盘布局失败：{err}"),
        },
    }
}

pub(crate) fn delete_keyboard(state: &RuntimeState, id: &str) -> ActionResult {
    if !state.host.uses_default_root() {
        return ActionResult {
            ok: false,
            message: "自定义测试目录跳过键盘删除".into(),
        };
    }
    match keytao_app_core::keyboard_library::delete_keyboard(state.host.clone(), id) {
        Ok(()) => ActionResult {
            ok: true,
            message: format!("已删除自定义键盘布局 {id}"),
        },
        Err(err) => ActionResult {
            ok: false,
            message: format!("删除键盘布局失败：{err}"),
        },
    }
}

pub(crate) fn load_keyboard_doc(
    state: &RuntimeState,
    id: &str,
    dark: bool,
) -> KeyboardDocModel {
    let kb_path = state.host.keyboard_path();
    let target_id = if id.trim().is_empty() {
        active_mobile_layout(state).id
    } else {
        id.trim().to_string()
    };
    let doc = keytao_theme::keyboard_store::get_keyboard_document(&kb_path, &target_id)
        .or_else(|_| {
            let fallback = active_mobile_layout(state);
            keytao_theme::keyboard_store::get_keyboard_document(&kb_path, &fallback.id)
        });
    let Ok(doc) = doc else {
        return KeyboardDocModel::default();
    };
    let layout: keytao_theme::mobile_layout::MobileLayout =
        serde_json::from_str(&doc.layout_json).unwrap_or_default();
    let hint_align = normalize_hint_align(layout.hint_align.as_deref(), "left");
    let bottom_hint_align = normalize_hint_align(layout.bottom_hint_align.as_deref(), "right");
    let number_row = match layout.number_row {
        keytao_theme::mobile_layout::MobileNumberRowMode::Auto => "auto",
        keytao_theme::mobile_layout::MobileNumberRowMode::Embedded => "embedded",
        keytao_theme::mobile_layout::MobileNumberRowMode::Hidden => "hidden",
    }
    .to_string();
    let accent = "#2563ebff";
    let space_label = "空格";
    let rows = keyboard_rows_from_slice(
        &layout.rows,
        &hint_align,
        &bottom_hint_align,
        space_label,
        None,
        accent,
        dark,
    );
    let ascii_rows = if layout.ascii_rows.is_empty() {
        default_qwerty_rows(space_label, None, accent, dark)
    } else {
        keyboard_rows_from_slice(
            &layout.ascii_rows,
            &hint_align,
            &bottom_hint_align,
            space_label,
            None,
            accent,
            dark,
        )
    };
    let number_rows = keyboard_rows_from_slice(
        &layout.number_rows,
        &hint_align,
        &bottom_hint_align,
        space_label,
        None,
        accent,
        dark,
    );
    let symbol_rows = keyboard_rows_from_slice(
        &layout.symbol_rows,
        &hint_align,
        &bottom_hint_align,
        space_label,
        None,
        accent,
        dark,
    );

    let toolbar_buttons = layout
        .toolbar_buttons
        .iter()
        .map(|btn| {
            let built_in_title = match btn.id.as_str() {
                "rime" => Some("方案菜单 (Rime)"),
                "language" => Some("中英切换"),
                "editor" => Some("光标记选面板"),
                "clipboard" => Some("剪贴板"),
                "emoji" => Some("表情 Emoji"),
                "layout" => Some("单手 / 悬浮布局"),
                "phrases" => Some("常用短语"),
                _ => None,
            };
            let built_in = built_in_title.is_some() && btn.action.is_none();
            let display_label = if !btn.label.is_empty() {
                btn.label.clone()
            } else {
                built_in_title.unwrap_or(btn.id.as_str()).to_string()
            };
            let (action_type, action_value, action_summary) = match &btn.action {
                Some(cmd) => {
                    let val = cmd.value.clone().unwrap_or_default();
                    let summary = if val.is_empty() {
                        format!("id: {} · {}", btn.id, cmd.command_type)
                    } else {
                        format!("id: {} · {}:{}", btn.id, cmd.command_type, val)
                    };
                    (cmd.command_type.clone(), val, summary)
                }
                None => (
                    String::new(),
                    String::new(),
                    format!("id: {} · 系统内置行为", btn.id),
                ),
            };
            KeyboardToolbarButtonModel {
                id: btn.id.clone(),
                label: btn.label.clone(),
                display_label,
                action_summary,
                action_type,
                action_value,
                enabled: btn.enabled,
                built_in,
            }
        })
        .collect();

    KeyboardDocModel {
        id: doc.id,
        name: doc.name,
        description: doc.description.unwrap_or_default(),
        built_in: doc.built_in,
        current: doc.current,
        has_mnemonics: doc.has_mnemonics,
        number_row,
        hint_align,
        bottom_hint_align,
        height: layout.height as f64,
        horizontal_gap: layout.horizontal_gap as f64,
        vertical_gap: layout.vertical_gap as f64,
        outer_inset: layout.outer_inset as f64,
        layout_json: doc.layout_json,
        rows,
        ascii_rows,
        number_rows,
        symbol_rows,
        toolbar_buttons,
    }
}

pub(crate) fn save_keyboard_doc(
    state: &RuntimeState,
    id: &str,
    layout_json: &str,
    apply: bool,
) -> ActionResult {
    if !state.host.uses_default_root() {
        return ActionResult {
            ok: false,
            message: "自定义测试目录跳过键盘布局保存".into(),
        };
    }
    match keytao_app_core::keyboard_library::save_keyboard_document(
        state.host.clone(),
        id,
        layout_json,
        apply,
    ) {
        Ok(saved) => ActionResult {
            ok: true,
            message: format!("已保存键盘布局「{}」({})", saved.name, saved.id),
        },
        Err(err) => ActionResult {
            ok: false,
            message: format!("保存键盘布局失败：{err}"),
        },
    }
}

fn parse_brief_command(raw: &str) -> Option<keytao_theme::mobile_layout::MobileCommand> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return None;
    }
    if let Some((kind, val)) = trimmed.split_once(':') {
        let kind = kind.trim();
        let val = val.trim();
        let mapped = match kind {
            "层" => "mode",
            "编辑" => "edit",
            "面板" => "panel",
            other => other,
        };
        return Some(keytao_theme::mobile_layout::MobileCommand {
            command_type: mapped.to_string(),
            value: (!val.is_empty()).then(|| val.to_string()),
            fallback_value: None,
        });
    }
    let command_type = match trimmed {
        "⌫" | "backspace" => "backspace",
        "⏎" | "enter" | "return" => "enter",
        "空格" | "space" => "space",
        "⇧" | "shift" => "shift",
        "中/英" | "keyboardMode" => "keyboardMode",
        _ => "input",
    };
    Some(keytao_theme::mobile_layout::MobileCommand {
        command_type: command_type.to_string(),
        value: (command_type == "input").then(|| trimmed.to_string()),
        fallback_value: None,
    })
}

pub(crate) fn mutate_keyboard_doc(
    state: &RuntimeState,
    id: &str,
    layer: &str,
    row_idx: usize,
    col_idx: usize,
    op: &str,
    payload_json: &str,
) -> ActionResult {
    if !state.host.uses_default_root() {
        return ActionResult {
            ok: false,
            message: "自定义测试目录跳过键盘布局编辑".into(),
        };
    }
    let kb_path = state.host.keyboard_path();
    let doc = match keytao_theme::keyboard_store::get_keyboard_document(&kb_path, id) {
        Ok(d) => d,
        Err(err) => {
            return ActionResult {
                ok: false,
                message: format!("读取键盘布局失败：{err}"),
            };
        }
    };
    let mut layout: keytao_theme::mobile_layout::MobileLayout =
        match serde_json::from_str(&doc.layout_json) {
            Ok(l) => l,
            Err(err) => {
                return ActionResult {
                    ok: false,
                    message: format!("解析键盘布局失败：{err}"),
                };
            }
        };
    let payload: serde_json::Value =
        serde_json::from_str(payload_json).unwrap_or(serde_json::Value::Null);

    if op == "update_layout" {
        if let Some(name) = payload.get("name").and_then(|v| v.as_str()) {
            let trimmed = name.trim();
            if !trimmed.is_empty() {
                layout.name = trimmed.to_string();
            }
        }
        if let Some(desc) = payload.get("description").and_then(|v| v.as_str()) {
            let trimmed = desc.trim();
            layout.description = (!trimmed.is_empty()).then(|| trimmed.to_string());
        }
        if let Some(nr) = payload.get("numberRow").and_then(|v| v.as_str()) {
            layout.number_row = match nr {
                "embedded" => keytao_theme::mobile_layout::MobileNumberRowMode::Embedded,
                "hidden" | "disabled" => keytao_theme::mobile_layout::MobileNumberRowMode::Hidden,
                _ => keytao_theme::mobile_layout::MobileNumberRowMode::Auto,
            };
        }
        if let Some(ha) = payload.get("hintAlign").and_then(|v| v.as_str()) {
            layout.hint_align = match ha {
                "left" | "center" | "right" => Some(ha.to_string()),
                _ => None,
            };
        }
        if let Some(bha) = payload.get("bottomHintAlign").and_then(|v| v.as_str()) {
            layout.bottom_hint_align = match bha {
                "left" | "center" | "right" => Some(bha.to_string()),
                _ => None,
            };
        }
        if let Some(h) = payload.get("height").and_then(|v| v.as_f64()) {
            layout.height = (h as f32).clamp(180.0, 380.0);
        }
        if let Some(g) = payload.get("horizontalGap").and_then(|v| v.as_f64()) {
            layout.horizontal_gap = (g as f32).clamp(0.0, 16.0);
        }
        if let Some(g) = payload.get("verticalGap").and_then(|v| v.as_f64()) {
            layout.vertical_gap = (g as f32).clamp(0.0, 16.0);
        }
        if let Some(g) = payload.get("outerInset").and_then(|v| v.as_f64()) {
            layout.outer_inset = (g as f32).clamp(0.0, 20.0);
        }
    } else if op.starts_with("toolbar_") {
        let default_toolbar = || -> Vec<keytao_theme::mobile_layout::MobileToolbarButton> {
            ["rime", "language", "editor", "clipboard", "emoji", "layout"]
                .into_iter()
                .map(|id| keytao_theme::mobile_layout::MobileToolbarButton {
                    id: id.into(),
                    label: String::new(),
                    action: None,
                    long_press: None,
                    icon: None,
                    enabled: true,
                })
                .collect()
        };
        match op {
            "toolbar_enable_custom" => {
                if layout.toolbar_buttons.is_empty() {
                    layout.toolbar_buttons = default_toolbar();
                }
            }
            "toolbar_reset_default" => {
                layout.toolbar_buttons.clear();
            }
            "toolbar_add_preset" => {
                if layout.toolbar_buttons.is_empty() {
                    layout.toolbar_buttons = default_toolbar();
                }
                let btn_id = payload
                    .get("id")
                    .and_then(|v| v.as_str())
                    .unwrap_or("")
                    .trim()
                    .to_string();
                let label = payload
                    .get("label")
                    .and_then(|v| v.as_str())
                    .unwrap_or("")
                    .trim()
                    .to_string();
                let action_type = payload
                    .get("actionType")
                    .and_then(|v| v.as_str())
                    .unwrap_or("")
                    .trim()
                    .to_string();
                let action_value = payload
                    .get("actionValue")
                    .and_then(|v| v.as_str())
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(ToString::to_string);
                if !btn_id.is_empty() && !layout.toolbar_buttons.iter().any(|b| b.id == btn_id) {
                    layout.toolbar_buttons.push(
                        keytao_theme::mobile_layout::MobileToolbarButton {
                            id: btn_id,
                            label,
                            action: (!action_type.is_empty()).then(|| {
                                keytao_theme::mobile_layout::MobileCommand {
                                    command_type: action_type,
                                    value: action_value,
                                    fallback_value: None,
                                }
                            }),
                            long_press: None,
                            icon: None,
                            enabled: true,
                        },
                    );
                }
            }
            "toolbar_add_custom" => {
                if layout.toolbar_buttons.is_empty() {
                    layout.toolbar_buttons = default_toolbar();
                }
                let mut idx = 1usize;
                while layout
                    .toolbar_buttons
                    .iter()
                    .any(|b| b.id == format!("custom_{idx}"))
                {
                    idx += 1;
                }
                layout
                    .toolbar_buttons
                    .push(keytao_theme::mobile_layout::MobileToolbarButton {
                        id: format!("custom_{idx}"),
                        label: format!("快捷{idx}"),
                        action: Some(keytao_theme::mobile_layout::MobileCommand {
                            command_type: "edit".into(),
                            value: Some("paste".into()),
                            fallback_value: None,
                        }),
                        long_press: None,
                        icon: None,
                        enabled: true,
                    });
            }
            "toolbar_toggle" => {
                if let Some(btn) = layout.toolbar_buttons.get_mut(row_idx) {
                    btn.enabled = !btn.enabled;
                }
            }
            "toolbar_move_up" => {
                if row_idx > 0 && row_idx < layout.toolbar_buttons.len() {
                    layout.toolbar_buttons.swap(row_idx - 1, row_idx);
                }
            }
            "toolbar_move_down" => {
                if row_idx + 1 < layout.toolbar_buttons.len() {
                    layout.toolbar_buttons.swap(row_idx, row_idx + 1);
                }
            }
            "toolbar_delete" => {
                if row_idx < layout.toolbar_buttons.len() {
                    layout.toolbar_buttons.remove(row_idx);
                }
            }
            "toolbar_update" => {
                if let Some(btn) = layout.toolbar_buttons.get_mut(row_idx) {
                    if let Some(lbl) = payload.get("label").and_then(|v| v.as_str()) {
                        btn.label = lbl.trim().to_string();
                    }
                    if let Some(at) = payload.get("actionType").and_then(|v| v.as_str()) {
                        let at = at.trim();
                        let av = payload
                            .get("actionValue")
                            .and_then(|v| v.as_str())
                            .map(str::trim)
                            .filter(|s| !s.is_empty())
                            .map(ToString::to_string);
                        btn.action = (!at.is_empty()).then(|| {
                            keytao_theme::mobile_layout::MobileCommand {
                                command_type: at.to_string(),
                                value: av,
                                fallback_value: None,
                            }
                        });
                    }
                }
            }
            _ => {
                return ActionResult {
                    ok: false,
                    message: format!("未知工具栏编辑操作：{op}"),
                };
            }
        }
    } else {
        let rows_ref: &mut Vec<Vec<keytao_theme::mobile_layout::MobileKey>> = match layer {
            "ascii" => {
                if layout.ascii_rows.is_empty() {
                    let default_layout =
                        keytao_theme::resolve_keyboard_from_paths(None, None).unwrap_or_default();
                    layout.ascii_rows = if default_layout.ascii_rows.is_empty() {
                        default_layout.rows
                    } else {
                        default_layout.ascii_rows
                    };
                }
                &mut layout.ascii_rows
            }
            "numbers" => &mut layout.number_rows,
            "symbols" => &mut layout.symbol_rows,
            _ => &mut layout.rows,
        };

        let make_default_key = || keytao_theme::mobile_layout::MobileKey {
            label: "新".into(),
            icon: None,
            value: Some("a".into()),
            ascii_label: None,
            ascii_value: None,
            rime_value: None,
            hint: None,
            bottom_hint: None,
            weight: Some(1.0),
            style: None,
            group: None,
            slots: None,
            mnemonic: None,
            action: Some(keytao_theme::mobile_layout::MobileCommand {
                command_type: "input".into(),
                value: Some("a".into()),
                fallback_value: None,
            }),
            ascii_action: None,
            swipe_up: None,
            swipe_down: None,
            swipe_left: None,
            swipe_right: None,
            long_press: None,
            ascii_long_press: None,
            alternates: Vec::new(),
            ascii_alternates: Vec::new(),
            row_span: None,
            stack_item_height: None,
            stack: Vec::new(),
        };

        match op {
            "update_key" => {
                let Some(key) = rows_ref.get_mut(row_idx).and_then(|r| r.get_mut(col_idx)) else {
                    return ActionResult {
                        ok: false,
                        message: "选中按键索引越界".into(),
                    };
                };
                if let Some(v) = payload.get("label").and_then(|v| v.as_str()) {
                    key.label = v.to_string();
                }
                if let Some(v) = payload.get("value").and_then(|v| v.as_str()) {
                    key.value = Some(v.trim().to_string());
                }
                if let Some(v) = payload.get("asciiLabel").and_then(|v| v.as_str()) {
                    let t = v.trim();
                    key.ascii_label = (!t.is_empty()).then(|| t.to_string());
                }
                if let Some(v) = payload.get("asciiValue").and_then(|v| v.as_str()) {
                    let t = v.trim();
                    key.ascii_value = (!t.is_empty()).then(|| t.to_string());
                }
                if let Some(ct) = payload.get("asciiCmdType").and_then(|v| v.as_str()) {
                    let ct = ct.trim();
                    let cv = payload
                        .get("asciiCmdValue")
                        .and_then(|v| v.as_str())
                        .map(str::trim)
                        .filter(|s| !s.is_empty())
                        .map(ToString::to_string);
                    if ct.is_empty() {
                        key.ascii_action = None;
                    } else {
                        key.ascii_action = Some(keytao_theme::mobile_layout::MobileCommand {
                            command_type: ct.to_string(),
                            value: cv,
                            fallback_value: None,
                        });
                    }
                }
                if let Some(s) = payload.get("asciiLongPress").and_then(|v| v.as_str()) {
                    key.ascii_long_press = parse_brief_command(s);
                }
                if let Some(alts) = payload.get("asciiAlternatesCsv").and_then(|v| v.as_str()) {
                    key.ascii_alternates = alts
                        .split([',', '，'])
                        .map(str::trim)
                        .filter(|s| !s.is_empty())
                        .map(|tok| {
                            if let Some((lbl, val)) = tok.split_once(':') {
                                keytao_theme::mobile_layout::MobileKeyAlternate {
                                    label: lbl.trim().to_string(),
                                    value: Some(val.trim().to_string()),
                                    rime_value: None,
                                    action: None,
                                }
                            } else {
                                keytao_theme::mobile_layout::MobileKeyAlternate {
                                    label: tok.to_string(),
                                    value: Some(tok.to_string()),
                                    rime_value: None,
                                    action: None,
                                }
                            }
                        })
                        .collect();
                }
                if let Some(v) = payload.get("hint").and_then(|v| v.as_str()) {
                    let t = v.trim();
                    key.hint = (!t.is_empty()).then(|| t.to_string());
                }
                if let Some(v) = payload.get("bottomHint").and_then(|v| v.as_str()) {
                    let t = v.trim();
                    key.bottom_hint = (!t.is_empty()).then(|| t.to_string());
                }
                if let Some(w) = payload.get("weight").and_then(|v| v.as_f64()) {
                    key.weight = Some((w as f32).clamp(0.5, 6.0));
                }
                if let Some(rs) = payload.get("rowSpan").and_then(|v| v.as_u64()) {
                    let clamped = (rs as u8).clamp(1, 8);
                    key.row_span = (clamped > 1).then_some(clamped);
                }
                if let Some(st) = payload.get("styleName").and_then(|v| v.as_str()) {
                    key.style = if st == "default" || st.trim().is_empty() {
                        None
                    } else {
                        Some(st.trim().to_string())
                    };
                }
                if let Some(ct) = payload.get("cmdType").and_then(|v| v.as_str()) {
                    let ct = ct.trim();
                    let cv = payload
                        .get("cmdValue")
                        .and_then(|v| v.as_str())
                        .map(str::trim)
                        .filter(|s| !s.is_empty())
                        .map(ToString::to_string);
                    if !ct.is_empty() {
                        key.action = Some(keytao_theme::mobile_layout::MobileCommand {
                            command_type: ct.to_string(),
                            value: cv,
                            fallback_value: None,
                        });
                    }
                }
                let is_space_or_bs = key
                    .action
                    .as_ref()
                    .is_some_and(|a| matches!(a.command_type.as_str(), "space" | "backspace" | "backspaceGesture"));
                if let Some(s) = payload.get("swipeUp").and_then(|v| v.as_str()) {
                    key.swipe_up = parse_brief_command(s);
                }
                if let Some(s) = payload.get("swipeDown").and_then(|v| v.as_str()) {
                    key.swipe_down = parse_brief_command(s);
                }
                if is_space_or_bs {
                    key.swipe_left = None;
                    key.swipe_right = None;
                } else {
                    if let Some(s) = payload.get("swipeLeft").and_then(|v| v.as_str()) {
                        key.swipe_left = parse_brief_command(s);
                    }
                    if let Some(s) = payload.get("swipeRight").and_then(|v| v.as_str()) {
                        key.swipe_right = parse_brief_command(s);
                    }
                }
                if let Some(s) = payload.get("longPress").and_then(|v| v.as_str()) {
                    key.long_press = parse_brief_command(s);
                }
                if let Some(alts) = payload.get("alternatesCsv").and_then(|v| v.as_str()) {
                    key.alternates = alts
                        .split([',', '，'])
                        .map(str::trim)
                        .filter(|s| !s.is_empty())
                        .map(|tok| {
                            if let Some((lbl, val)) = tok.split_once(':') {
                                keytao_theme::mobile_layout::MobileKeyAlternate {
                                    label: lbl.trim().to_string(),
                                    value: Some(val.trim().to_string()),
                                    rime_value: None,
                                    action: None,
                                }
                            } else {
                                keytao_theme::mobile_layout::MobileKeyAlternate {
                                    label: tok.to_string(),
                                    value: Some(tok.to_string()),
                                    rime_value: None,
                                    action: None,
                                }
                            }
                        })
                        .collect();
                }
            }
            "insert_left" => {
                if let Some(row) = rows_ref.get_mut(row_idx) {
                    let at = col_idx.min(row.len());
                    row.insert(at, make_default_key());
                }
            }
            "insert_right" => {
                if let Some(row) = rows_ref.get_mut(row_idx) {
                    let at = (col_idx + 1).min(row.len());
                    row.insert(at, make_default_key());
                }
            }
            "move_left" => {
                if let Some(row) = rows_ref.get_mut(row_idx) {
                    if col_idx > 0 && col_idx < row.len() {
                        row.swap(col_idx - 1, col_idx);
                    }
                }
            }
            "move_right" => {
                if let Some(row) = rows_ref.get_mut(row_idx) {
                    if col_idx + 1 < row.len() {
                        row.swap(col_idx, col_idx + 1);
                    }
                }
            }
            "delete_key" => {
                if let Some(row) = rows_ref.get_mut(row_idx) {
                    if row.len() > 1 && col_idx < row.len() {
                        row.remove(col_idx);
                    } else {
                        return ActionResult {
                            ok: false,
                            message: "当前行至少保留 1 个按键".into(),
                        };
                    }
                }
            }
            "insert_row_above" => {
                let at = row_idx.min(rows_ref.len());
                rows_ref.insert(at, vec![make_default_key()]);
            }
            "insert_row_below" => {
                let at = (row_idx + 1).min(rows_ref.len());
                rows_ref.insert(at, vec![make_default_key()]);
            }
            "delete_row" => {
                if rows_ref.len() > 1 && row_idx < rows_ref.len() {
                    rows_ref.remove(row_idx);
                } else {
                    return ActionResult {
                        ok: false,
                        message: "当前层至少保留 1 行按键".into(),
                    };
                }
            }
            _ => {
                return ActionResult {
                    ok: false,
                    message: format!("未知键盘编辑操作：{op}"),
                };
            }
        }
    }

    let next_json = match serde_json::to_string(&layout) {
        Ok(j) => j,
        Err(err) => {
            return ActionResult {
                ok: false,
                message: format!("序列化键盘配置失败：{err}"),
            };
        }
    };
    match keytao_app_core::keyboard_library::save_keyboard_document(
        state.host.clone(),
        id,
        &next_json,
        doc.current || doc.built_in,
    ) {
        Ok(saved) => ActionResult {
            ok: true,
            message: if saved.id != id {
                format!("已基于内置布局自动派生自定义副本「{}」({}) 并保存", saved.name, saved.id)
            } else {
                format!("已保存键盘布局「{}」修改", saved.name)
            },
        },
        Err(err) => ActionResult {
            ok: false,
            message: format!("保存键盘布局失败：{err}"),
        },
    }
}

pub(crate) fn export_keyboard(state: &RuntimeState, id: &str) -> ActionResult {
    if !state.host.uses_default_root() {
        return ActionResult {
            ok: false,
            message: "自定义测试目录不支持导出键盘布局".into(),
        };
    }
    match keytao_app_core::keyboard_library::export_keyboard(state.host.clone(), id) {
        Ok(exp) => {
            let copied = crate::core_runtime::copy_to_clipboard(&exp.share_string).ok;
            ActionResult {
                ok: true,
                message: if exp.use_file {
                    if copied {
                        "键盘配置较长（已复制分享串到剪贴板，建议同时使用「导出文件」）".into()
                    } else {
                        "该键盘配置超过 4000 字符，请使用「导出文件」分享".into()
                    }
                } else if copied {
                    "已复制键盘分享串到剪贴板".into()
                } else {
                    exp.share_string
                },
            }
        }
        Err(err) => ActionResult {
            ok: false,
            message: format!("导出键盘布局失败：{err}"),
        },
    }
}

pub(crate) fn import_keyboard(state: &RuntimeState, text: &str, overwrite: bool) -> ActionResult {
    if !state.host.uses_default_root() {
        return ActionResult {
            ok: false,
            message: "自定义测试目录不支持导入键盘布局".into(),
        };
    }
    let trimmed = text.trim();
    if trimmed.is_empty() {
        return ActionResult {
            ok: false,
            message: "请粘贴键盘分享串或 YAML/JSON 内容".into(),
        };
    }
    match keytao_app_core::keyboard_library::import_keyboard(state.host.clone(), trimmed, overwrite) {
        Ok(res) => ActionResult {
            ok: true,
            message: format!("已导入键盘布局「{}」({})", res.name, res.disposition),
        },
        Err(err) => ActionResult {
            ok: false,
            message: format!("导入键盘布局失败：{err}"),
        },
    }
}

pub(crate) async fn export_keyboard_file(state: &RuntimeState, id: &str) -> ActionResult {
    if !state.host.uses_default_root() {
        return ActionResult {
            ok: false,
            message: "自定义测试目录不支持导出键盘布局".into(),
        };
    }
    let exp = match keytao_app_core::keyboard_library::export_keyboard(state.host.clone(), id) {
        Ok(e) => e,
        Err(err) => {
            return ActionResult {
                ok: false,
                message: format!("导出键盘布局失败：{err}"),
            };
        }
    };
    let default_name = format!("{}.json", id.replace('/', "_"));
    let dest = match save_file_dialog("导出键盘布局文件", &default_name).await {
        Ok(p) => p,
        Err(msg) => return ActionResult { ok: false, message: msg },
    };
    match std::fs::write(&dest, exp.json.as_bytes()) {
        Ok(()) => ActionResult {
            ok: true,
            message: format!("已导出键盘布局至 {dest}"),
        },
        Err(err) => ActionResult {
            ok: false,
            message: format!("写入键盘文件失败：{err}"),
        },
    }
}

pub(crate) async fn import_keyboard_file(
    state: &RuntimeState,
    path_or_text: &str,
    overwrite: bool,
) -> ActionResult {
    let trimmed = path_or_text.trim();
    let text = if trimmed.is_empty() {
        let path = match pick_file_dialog(
            "选择键盘布局文件（JSON / YAML）",
            &["json", "yaml", "yml", "txt"],
        )
        .await
        {
            Ok(p) => p,
            Err(msg) => return ActionResult { ok: false, message: msg },
        };
        match std::fs::read_to_string(&path) {
            Ok(t) if t.len() <= 384 * 1024 => t,
            Ok(_) => {
                return ActionResult {
                    ok: false,
                    message: "键盘文件超过 384 KB 上限".into(),
                };
            }
            Err(err) => {
                return ActionResult {
                    ok: false,
                    message: format!("读取键盘文件失败：{err}"),
                };
            }
        }
    } else if std::path::Path::new(trimmed).is_file() {
        match std::fs::read_to_string(trimmed) {
            Ok(t) => t,
            Err(err) => {
                return ActionResult {
                    ok: false,
                    message: format!("读取键盘文件失败：{err}"),
                };
            }
        }
    } else {
        trimmed.to_string()
    };
    import_keyboard(state, &text, overwrite)
}

pub(crate) async fn import_theme_background(
    state: &RuntimeState,
    target: &str,
    field: &str,
    path_override: &str,
) -> ActionResult {
    if !state.host.uses_default_root() {
        return ActionResult {
            ok: false,
            message: "自定义测试目录跳过背景图片导入".into(),
        };
    }
    let path = if !path_override.trim().is_empty() {
        path_override.trim().to_string()
    } else {
        match pick_file_dialog(
            "选择主题背景图片（PNG / JPG / WebP）",
            &["png", "jpg", "jpeg", "webp"],
        )
        .await
        {
            Ok(p) => p,
            Err(msg) => return ActionResult { ok: false, message: msg },
        }
    };
    let bytes = match std::fs::read(&path) {
        Ok(b) if !b.is_empty() && b.len() <= 24 * 1024 * 1024 => b,
        Ok(_) => {
            return ActionResult {
                ok: false,
                message: "背景图片为空或超过 24 MB 上限".into(),
            };
        }
        Err(err) => {
            return ActionResult {
                ok: false,
                message: format!("读取背景图片失败：{err}"),
            };
        }
    };
    let png_bytes = match image::load_from_memory(&bytes) {
        Ok(img) => {
            // Downscale oversized photos to max 1600px longest edge (matching Flutter).
            let resized = if img.width().max(img.height()) > 1600 {
                img.resize(1600, 1600, image::imageops::FilterType::Lanczos3)
            } else {
                img
            };
            let mut out = std::io::Cursor::new(Vec::new());
            if let Err(err) = resized.write_to(&mut out, image::ImageFormat::Png) {
                return ActionResult {
                    ok: false,
                    message: format!("转换背景图片为 PNG 失败：{err}"),
                };
            }
            out.into_inner()
        }
        Err(err) => {
            return ActionResult {
                ok: false,
                message: format!("无法解析图片文件：{err}"),
            };
        }
    };
    use sha2::{Digest, Sha256};
    let digest = format!("{:x}", Sha256::digest(&png_bytes));
    let bg_id = format!("custom-{digest}");
    let bg_dir = state.host.root.join("theme-backgrounds");
    if let Err(err) = std::fs::create_dir_all(&bg_dir) {
        return ActionResult {
            ok: false,
            message: format!("创建背景目录失败：{err}"),
        };
    }
    if let Err(err) = std::fs::write(bg_dir.join(format!("{bg_id}.png")), &png_bytes) {
        return ActionResult {
            ok: false,
            message: format!("保存背景图片失败：{err}"),
        };
    }
    let norm_target = if target.trim() == "dark" { "dark" } else { "light" };
    let val_json = serde_json::to_string(&bg_id).unwrap_or_default();
    match keytao_app_core::theme_library::update_theme_editor(
        state.host.clone(),
        norm_target,
        field,
        Some(&val_json),
    ) {
        Ok(_) => ActionResult {
            ok: true,
            message: format!("已导入自定义背景图 ({})", &bg_id[..16.min(bg_id.len())]),
        },
        Err(err) => ActionResult {
            ok: false,
            message: format!("应用自定义背景图失败：{err}"),
        },
    }
}

pub(crate) async fn export_theme_file(state: &RuntimeState, id: &str) -> ActionResult {
    let exp = match keytao_app_core::theme_library::export_theme(state.host.clone(), id) {
        Ok(e) => e,
        Err(err) => {
            return ActionResult {
                ok: false,
                message: format!("导出主题失败：{err}"),
            };
        }
    };
    let default_name = format!("{}.json", id.replace('/', "_"));
    let dest = match save_file_dialog("导出主题文件", &default_name).await {
        Ok(p) => p,
        Err(msg) => return ActionResult { ok: false, message: msg },
    };
    match std::fs::write(&dest, exp.json.as_bytes()) {
        Ok(()) => ActionResult {
            ok: true,
            message: format!("已导出主题至 {dest}"),
        },
        Err(err) => ActionResult {
            ok: false,
            message: format!("写入主题文件失败：{err}"),
        },
    }
}

pub(crate) async fn import_theme_file(
    state: &RuntimeState,
    path_override: &str,
    overwrite: bool,
) -> ActionResult {
    let path = if !path_override.trim().is_empty() {
        path_override.trim().to_string()
    } else {
        match pick_file_dialog(
            "选择主题文件（JSON / YAML）",
            &["json", "yaml", "yml", "txt"],
        )
        .await
        {
            Ok(p) => p,
            Err(msg) => return ActionResult { ok: false, message: msg },
        }
    };
    let text = match std::fs::read_to_string(&path) {
        Ok(t) if t.len() <= 96 * 1024 => t,
        Ok(_) => {
            return ActionResult {
                ok: false,
                message: "主题文件超过 96 KB 上限".into(),
            };
        }
        Err(err) => {
            return ActionResult {
                ok: false,
                message: format!("读取主题文件失败：{err}"),
            };
        }
    };
    import_theme(state, &text, overwrite)
}
