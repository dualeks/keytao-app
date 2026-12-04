//! KeyTao on Windows: the host over the Rust data crate (`exact_app_data::KeyTao`) and the baked plan.
#![cfg_attr(target_os = "windows", windows_subsystem = "windows")]

include!(concat!(env!("OUT_DIR"), "/entry.rs"));
