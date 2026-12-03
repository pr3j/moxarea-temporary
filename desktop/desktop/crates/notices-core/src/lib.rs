//! Core logic for the Expert Notices desktop app: SQLite storage, attachments,
//! backup (compatible with the Flutter app), and the Word opinion draft.

pub mod backup;
pub mod crypto;
pub mod db;
pub mod docx;
pub mod jalali;
pub mod labels;
pub mod reminders;
pub mod session;
pub mod settings;
pub mod storage;
pub mod sync;
pub mod time;
pub mod vault;
pub mod xlsx;
pub mod yaml;

pub use db::{Db, Row, SYNC_TABLES};
pub use session::Session;

#[derive(Debug)]
pub enum Error {
    Db(rusqlite::Error),
    Io(std::io::Error),
    Zip(zip::result::ZipError),
    Json(serde_json::Error),
    Msg(String),
}

pub type Result<T> = std::result::Result<T, Error>;

impl std::fmt::Display for Error {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Error::Db(e) => write!(f, "database error: {e}"),
            Error::Io(e) => write!(f, "io error: {e}"),
            Error::Zip(e) => write!(f, "zip error: {e}"),
            Error::Json(e) => write!(f, "json error: {e}"),
            Error::Msg(m) => write!(f, "{m}"),
        }
    }
}

impl std::error::Error for Error {}

impl From<rusqlite::Error> for Error {
    fn from(e: rusqlite::Error) -> Self { Error::Db(e) }
}
impl From<std::io::Error> for Error {
    fn from(e: std::io::Error) -> Self { Error::Io(e) }
}
impl From<zip::result::ZipError> for Error {
    fn from(e: zip::result::ZipError) -> Self { Error::Zip(e) }
}
impl From<serde_json::Error> for Error {
    fn from(e: serde_json::Error) -> Self { Error::Json(e) }
}
