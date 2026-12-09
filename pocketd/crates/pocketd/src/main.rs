mod serve;
mod state;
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
    Serve,
    /// Print the version.
    Version,
}

fn main() {
    match Cli::parse().command {
        Command::Version => println!("pocketd {}", env!("CARGO_PKG_VERSION")),
        Command::Serve => {
            // One thread is plenty for one phone, and keeps an idle process cheap.
            let runtime = tokio::runtime::Builder::new_current_thread()
                .enable_all()
                .build()
                .expect("tokio runtime");
            let code = runtime.block_on(serve::run());
            // Stdin's blocking reader would hold a normal runtime drop open.
            runtime.shutdown_background();
            std::process::exit(code);
        }
    }
}
