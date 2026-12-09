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
        Command::Serve => todo!("serve arrives in task 7"),
    }
}
