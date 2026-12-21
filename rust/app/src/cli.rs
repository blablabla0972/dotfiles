use std::ffi::OsString;

use clap::{Arg, ArgAction, Command, value_parser};

/// The command `units::dispatch` gets when argv names no subcommand.
pub const ROOT: &str = "rice-backends";

fn rest() -> Arg {
    Arg::new("args")
        .num_args(0..)
        .trailing_var_arg(true)
        .allow_hyphen_values(true)
        .value_parser(value_parser!(OsString))
}

/// Routes argv to a command. Anything this parser rejects runs the original, so it never
/// has to match every way the original accepts its arguments.
pub fn command() -> Command {
    Command::new(ROOT)
        .disable_help_flag(true)
        .disable_version_flag(true)
        .subcommand(Command::new("telemetry").arg(rest()))
        .subcommand(Command::new("clipboard").arg(rest()))
        .subcommand(Command::new("launcher").arg(rest()))
        .subcommand(Command::new("hotspot").arg(rest()))
        .arg(
            Arg::new("daemonize")
                .long("daemonize")
                .action(ArgAction::Count),
        )
        .arg(Arg::new("json").long("json").action(ArgAction::Count))
        .arg(Arg::new("kind").long("kind").action(ArgAction::Count))
        .arg(
            Arg::new("no-duplicate")
                .long("no-duplicate")
                .action(ArgAction::Count),
        )
        .arg(Arg::new("path").long("path").action(ArgAction::Count))
        .arg(Arg::new("pid").long("pid").action(ArgAction::Count))
        .arg(
            Arg::new("private-check-compat")
                .long("private-check-compat")
                .action(ArgAction::Count),
        )
        .arg(
            Arg::new("processes")
                .long("processes")
                .action(ArgAction::Count),
        )
        .arg(Arg::new("short-d").short('d').action(ArgAction::Count))
        .arg(Arg::new("short-p").short('p').action(ArgAction::Count))
        .arg(Arg::new("title").long("title").action(ArgAction::Count))
        .arg(rest())
}
