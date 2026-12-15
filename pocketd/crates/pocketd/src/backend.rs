//! Which terminals pocketd serves: herdr-core's, tmux's, or both.
// Used from plan 06 on (serve --backend), which removes this line.
#![allow(dead_code)]

/// `pocketd serve --backend hc|tmux|both`.
#[derive(Clone, Copy, Debug, PartialEq, Eq, clap::ValueEnum)]
pub enum Backend {
    Hc,
    Tmux,
    Both,
}

impl Backend {
    /// herdr-core's terminals are served.
    pub fn hc(self) -> bool {
        matches!(self, Backend::Hc | Backend::Both)
    }

    /// tmux's panes are served.
    pub fn tmux(self) -> bool {
        matches!(self, Backend::Tmux | Backend::Both)
    }

    /// The flag's own word, as `hello` reports it.
    pub fn as_str(self) -> &'static str {
        match self {
            Backend::Hc => "hc",
            Backend::Tmux => "tmux",
            Backend::Both => "both",
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use clap::ValueEnum;

    #[test]
    fn each_backend_says_what_it_serves() {
        let cases = [
            (Backend::Hc, true, false, "hc"),
            (Backend::Tmux, false, true, "tmux"),
            (Backend::Both, true, true, "both"),
        ];
        for (b, hc, tmux, word) in cases {
            assert_eq!((b.hc(), b.tmux(), b.as_str()), (hc, tmux, word), "{b:?}");
            // The flag's word is the same word.
            assert_eq!(Backend::from_str(word, false), Ok(b));
        }
        assert!(Backend::from_str("herdr", false).is_err());
    }
}
