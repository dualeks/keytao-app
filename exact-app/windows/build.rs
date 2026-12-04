fn main() {
    let source: exact_app_data::KeyTao = exact_app_data::KeyTao::default();
    let host_work = exact_bake::hands_out_work!(source);
    exact_bake::host::app(
        "windows",
        "..",
        exact_bake::named!(exact_app_data::KeyTao, source),
        host_work,
    );
}
