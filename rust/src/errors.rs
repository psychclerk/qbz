//! Errors and non-local control flow.
#[derive(Debug, Clone)]
pub struct QbzErr {
    pub msg: String,
    pub line: u32,
}

impl QbzErr {
    pub fn new(msg: impl Into<String>, line: u32) -> QbzErr {
        QbzErr { msg: msg.into(), line }
    }
}

impl std::fmt::Display for QbzErr {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{} (line {})", self.msg, self.line)
    }
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Flow {
    Return,
    ExitFor,
    ExitWhile,
    ExitDo,
}

#[derive(Debug)]
pub enum Abort {
    Err(QbzErr),
    Flow(Flow),
}

impl From<QbzErr> for Abort {
    fn from(e: QbzErr) -> Abort {
        Abort::Err(e)
    }
}

pub type R<T> = Result<T, Abort>;

pub fn err(msg: impl Into<String>, line: u32) -> Abort {
    Abort::Err(QbzErr::new(msg, line))
}

/// Formats a message with a line number prefix and returns it as an Abort.
#[macro_export]
macro_rules! qbz_err {
    ($line:expr, $($arg:tt)*) => {
        $crate::errors::err(format!($($arg)*), $line)
    };
}
