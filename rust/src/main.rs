//! CLI: run, repl, version.

use qbz::errors::*;
use qbz::interp::Interp;
use qbz::parser::{IncludeLoader, Parser};
use std::io::Write;

fn usage() -> &'static str {
    "QBZ - a structured BASIC language (Rust implementation)\n\nUsage:\n  qbz run <file.bas>    Run a QBZ program\n  qbz repl              Start an interactive session\n  qbz version           Print the version\n"
}

struct Program {
    stmts: Vec<qbz::value::Stmt>,
}

fn load_program(path: &str) -> Result<Program, String> {
    let src = std::fs::read_to_string(path)
        .map_err(|_| format!("error: cannot open '{}'", path))?;
    let toks = qbz::lexer::Lexer::new(&src)
        .tokenize()
        .map_err(|e| format!("error: lexical error in '{}' (line {}): {}", path, e.line, e.msg))?;
    let mut loader = IncludeLoader::new();
    loader.base_dir = std::fs::canonicalize(path)
        .ok()
        .and_then(|p| p.parent().map(|d| d.to_path_buf()))
        .unwrap_or_default();
    let mut p = Parser::new(toks, Some(&loader));
    match p.parse_program() {
        Ok(stmts) => Ok(Program { stmts }),
        Err(pe) => Err(format!("error: syntax error in '{}' (line {}): {}", path, pe.line, pe.msg)),
    }
}

fn run_file(path: &str) -> Result<(), i32> {
    let program = match load_program(path) {
        Ok(p) => p,
        Err(msg) => {
            eprintln!("{}", msg);
            return Err(1);
        }
    };
    let mut it = Interp::new();
    match it.run(&program.stmts) {
        Ok(()) => Ok(()),
        Err(Abort::Err(e)) => {
            eprintln!("Runtime error (line {}): {}", e.line, e.msg);
            Err(1)
        }
        Err(_) => {
            eprintln!("Internal error");
            Err(1)
        }
    }
}

fn repl() {
    let mut it = Interp::new();
    println!("QBZ 0.6.0 (Rust) - type statements, Ctrl+C to exit");
    loop {
        print!("> ");
        let _ = std::io::stdout().flush();
        let mut line = String::new();
        if std::io::stdin().read_line(&mut line).unwrap_or(0) == 0 {
            break;
        }
        let src = if line.trim().ends_with(|c: char| c.is_ascii_alphabetic()) {
            // heuristic: allow one-line programs; block statements need END
            line.clone()
        } else {
            line.clone()
        };
        let full = if needs_end(&line) { format!("{}\n", src.trim_end()) } else { src };
        match qbz::lexer::Lexer::new(&format!("{}\n", full)).tokenize() {
            Ok(toks) => {
                let mut p = Parser::new(toks, None);
                match p.parse_program() {
                    Ok(stmts) => {
                        let globals = it.globals.clone();
                        for s in &stmts {
                            if let Err(e) = it.exec_stmts(std::slice::from_ref(s), &globals) {
                                match e {
                                    Abort::Err(ee) => println!("error (line {}): {}", ee.line, ee.msg),
                                    _ => {}
                                }
                            }
                        }
                    }
                    Err(pe) => println!("syntax error (line {}): {}", pe.line, pe.msg),
                }
            }
            Err(le) => println!("lexical error (line {}): {}", le.line, le.msg),
        }
    }
}

fn needs_end(line: &str) -> bool {
    let lower = line.trim().to_ascii_lowercase();
    matches!(
        lower.split_whitespace().next().unwrap_or(""),
        "sub" | "function" | "class" | "module" | "if" | "select" | "for" | "while" | "do"
    )
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    if args.len() < 2 {
        eprint!("{}", usage());
        std::process::exit(1);
    }
    match args[1].as_str() {
        "run" => {
            if args.len() < 3 {
                eprintln!("error: 'run' needs a .bas file");
                std::process::exit(1);
            }
            if run_file(&args[2]).is_err() {
                std::process::exit(1);
            }
        }
        "repl" => repl(),
        "version" => println!("QBZ 0.6.0 (Rust implementation)"),
        cmd => {
            if cmd.ends_with(".bas") {
                if run_file(cmd).is_err() {
                    std::process::exit(1);
                }
            } else {
                eprint!("{}", usage());
                std::process::exit(1);
            }
        }
    }
}
