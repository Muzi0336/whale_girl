use crate::gtk_runtime::Gtk;
use crate::paths::Paths;
use std::error::Error;

pub fn run(gtk: Gtk, paths: Paths) -> Result<(), Box<dyn Error>> {
    crate::app::run(gtk, paths)
}
