mod backend;
mod child;
mod context;
mod fs;
mod gallery;
mod layout;
mod mod_source;
mod mods;
mod ovchar;
mod preview;
mod project;
mod screen;
mod serve;
mod start;
mod state;
mod summarize;
mod supervisor;
mod tmux;
mod wire_io;

use clap::{Parser, Subcommand};

#[derive(Parser)]
#[command(name = "pocketd", disable_version_flag = true)]
struct Cli {
    #[command(subcommand)]
    command: Command,
}

#[derive(Subcommand)]
enum Command {
    /// Serve the phone over stdin/stdout until stdin closes.
    Serve {
        /// The herdr-core session to talk to.
        #[arg(long, default_value = "default")]
        session: String,
        /// Which terminals to serve: herdr-core's, tmux's, or both.
        #[arg(long, value_enum, default_value_t = backend::Backend::Hc)]
        backend: backend::Backend,
    },
    /// Print what this machine has (herdr-core, tmux) as one JSON line; changes nothing.
    Backends {
        /// The herdr-core session to look for.
        #[arg(long, default_value = "default")]
        session: String,
    },
    /// Own Ovchar's sessions past the SSH connection: a private, single-instance,
    /// local-socket-only process. Foreground unless --detach.
    Supervisor {
        /// The private runtime directory (default: $XDG_STATE_HOME/pocketdevdesk, else
        /// ~/.local/state/pocketdevdesk; never $XDG_RUNTIME_DIR, which logout can remove).
        #[arg(long)]
        runtime_dir: Option<std::path::PathBuf>,
        /// Start it in its own session away from this terminal, print its pid, return.
        #[arg(long)]
        detach: bool,
    },
    /// Work with mods.
    Mod {
        #[command(subcommand)]
        command: ModCommand,
    },
    /// Print the version.
    Version,
}

#[derive(Subcommand)]
enum ModCommand {
    /// Run a mod's collect once and check what it prints.
    Check {
        /// The mod folder, with its mod.json.
        dir: std::path::PathBuf,
    },
    /// Make a starter mod in ~/.config/pocketdevdesk/mods/<name>/.
    New {
        /// The mod's folder name.
        name: String,
    },
    /// Print the gallery catalogue as JSON, for tool/build-gallery.sh.
    #[command(hide = true)]
    GalleryJson,
    /// Fetch a mod from an https git URL, show what it is, install it after a typed y.
    Add {
        /// https://<host>/<path> of a git repository with a mod.json at the top.
        url: String,
    },
}

fn main() {
    match Cli::parse().command {
        Command::Version => println!("pocketd {}", env!("CARGO_PKG_VERSION")),
        Command::Mod {
            command: ModCommand::Check { dir },
        } => std::process::exit(mods::check(&dir)),
        Command::Mod {
            command: ModCommand::Add { url },
        } => std::process::exit(mod_source::add_cli(&url)),
        Command::Mod {
            command: ModCommand::New { name },
        } => std::process::exit(mods::new_cli(&name)),
        Command::Mod {
            command: ModCommand::GalleryJson,
        } => println!(
            "{}",
            serde_json::to_string_pretty(&gallery::catalogue_json()).expect("json")
        ),
        Command::Supervisor {
            runtime_dir,
            detach,
        } => std::process::exit(supervisor::run(runtime_dir, detach)),
        Command::Backends { session } => {
            let runtime = tokio::runtime::Builder::new_current_thread()
                .enable_all()
                .build()
                .expect("tokio runtime");
            println!("{}", runtime.block_on(backend::detect(&session)));
        }
        Command::Serve { session, backend } => {
            // One thread is plenty for one phone, and keeps an idle process cheap.
            let runtime = tokio::runtime::Builder::new_current_thread()
                .enable_all()
                .build()
                .expect("tokio runtime");
            let code = runtime.block_on(serve::run(&session, backend));
            // Stdin's blocking reader would hold a normal runtime drop open.
            runtime.shutdown_background();
            std::process::exit(code);
        }
    }
}
