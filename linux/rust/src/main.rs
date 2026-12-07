mod api;
mod app;
mod gtk_runtime;
mod offline;
mod paths;
mod service;
mod settings_schema;
mod ui;

use std::process::ExitCode;

fn main() -> ExitCode {
    match run() {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("鲸鲸 Linux 启动器无法启动：{error}");
            ExitCode::FAILURE
        }
    }
}

fn run() -> Result<(), Box<dyn std::error::Error>> {
    let paths = paths::Paths::resolve()?;
    if std::env::args().any(|argument| argument == "--service") {
        service::run_service(paths)?;
        return Ok(());
    }
    let gtk = gtk_runtime::Gtk::load()?;
    ui::run(gtk, paths)
}
