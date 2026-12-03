use crate::{vault::Keys, Db};

/// Everything that exists only while the app is unlocked.
pub struct Session {
    pub db: Db,
    pub keys: Keys,
}
