use clap::ArgMatches;
use std::process::ExitCode;

pub fn run(matches: &ArgMatches) -> ExitCode {
    let mut args = vec!["rice-telemetry".to_string()];
    if matches.get_count("processes") > 0 {
        args.push("--processes".to_string());
    }
    args.extend(
        matches
            .get_many::<std::ffi::OsString>("args")
            .into_iter()
            .flatten()
            .map(|arg| arg.to_string_lossy().into_owned()),
    );
    rice_telemetry::run_args(&args);
    ExitCode::SUCCESS
}
