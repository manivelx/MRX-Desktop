//! Safe Desktop Entry Exec parsing and field-code expansion.
//!
//! The output is an argv vector for std::process::Command. No shell is
//! involved, and shell metacharacters are never interpreted.

use std::{
    env, fs,
    os::unix::fs::PermissionsExt,
    path::{Path, PathBuf},
};

#[derive(Debug, Clone)]
pub struct ExecContext<'a> {
    pub application_name: &'a str,
    pub icon: Option<&'a str>,
    pub desktop_file: &'a Path,
    pub files: &'a [PathBuf],
    pub urls: &'a [String],
}

/// Convert a Desktop Entry Exec value into a resolved executable and argv.
pub fn expand_exec(
    exec: &str,
    context: &ExecContext<'_>,
) -> anyhow::Result<Vec<std::ffi::OsString>> {
    let tokens = tokenize(exec)?;
    anyhow::ensure!(!tokens.is_empty(), "Exec has no command");

    let mut argv = Vec::new();
    for token in tokens {
        match token.as_str() {
            "%F" => argv.extend(context.files.iter().map(|path| path.as_os_str().to_owned())),
            "%U" => argv.extend(
                context
                    .urls
                    .iter()
                    .map(|url| std::ffi::OsString::from(url.as_str())),
            ),
            "%i" => {
                if let Some(icon) = context.icon.filter(|value| !value.is_empty()) {
                    argv.push("--icon".into());
                    argv.push(icon.into());
                }
            }
            _ => {
                if let Some(value) = expand_token(&token, context)? {
                    argv.push(value.into());
                }
            }
        }
    }

    anyhow::ensure!(!argv.is_empty(), "Exec expansion removed the command");
    let command = argv[0]
        .to_str()
        .ok_or_else(|| anyhow::anyhow!("executable name is not valid UTF-8"))?;
    let executable = resolve_executable(command)
        .ok_or_else(|| anyhow::anyhow!("executable not found or not executable: {command}"))?;
    argv[0] = executable.into_os_string();
    Ok(argv)
}

fn tokenize(exec: &str) -> anyhow::Result<Vec<String>> {
    const RESERVED: &str = "'><~|&;$*?#()\x60";
    let mut result = Vec::new();
    let mut current = String::new();
    let mut quoted = false;
    let mut started = false;
    let mut chars = exec.chars();

    while let Some(character) = chars.next() {
        match character {
            '"' => {
                quoted = !quoted;
                started = true;
            }
            '\\' => {
                let escaped = chars
                    .next()
                    .ok_or_else(|| anyhow::anyhow!("Exec ends with an escape"))?;
                let permitted = if quoted {
                    matches!(escaped, '"' | '\\' | '$' | '\x60')
                } else {
                    escaped.is_ascii_whitespace()
                        || escaped == '\\'
                        || escaped == '"'
                        || RESERVED.contains(escaped)
                };
                anyhow::ensure!(permitted, "invalid Exec escape");
                current.push(escaped);
                started = true;
            }
            value if value.is_ascii_whitespace() && !quoted => {
                if started {
                    result.push(std::mem::take(&mut current));
                    started = false;
                }
            }
            value if !quoted && RESERVED.contains(value) => {
                anyhow::bail!("unescaped reserved character in Exec");
            }
            value => {
                current.push(value);
                started = true;
            }
        }
    }

    anyhow::ensure!(!quoted, "Exec has an unterminated double quote");
    if started {
        result.push(current);
    }
    Ok(result)
}

fn expand_token(token: &str, context: &ExecContext<'_>) -> anyhow::Result<Option<String>> {
    let mut result = String::new();
    let mut chars = token.chars();
    let mut has_file_or_url = false;
    let mut had_field_code = false;

    while let Some(character) = chars.next() {
        if character != '%' {
            result.push(character);
            continue;
        }

        had_field_code = true;
        let code = chars
            .next()
            .ok_or_else(|| anyhow::anyhow!("Exec ends with an incomplete field code"))?;
        match code {
            '%' => result.push('%'),
            'c' => result.push_str(context.application_name),
            'k' => result.push_str(&context.desktop_file.to_string_lossy()),
            'f' => {
                if let Some(path) = context.files.first() {
                    result.push_str(&path.to_string_lossy());
                    has_file_or_url = true;
                } else {
                    return Ok(None);
                }
            }
            'u' => {
                if let Some(url) = context.urls.first() {
                    result.push_str(url);
                    has_file_or_url = true;
                } else {
                    return Ok(None);
                }
            }
            'F' | 'U' | 'i' => {
                anyhow::bail!("multi-argument field code must be a standalone argument")
            }
            'd' | 'D' | 'n' | 'N' | 'v' | 'm' => {}
            other => anyhow::bail!("unsupported Exec field code %{other}"),
        }
    }

    if had_field_code && !has_file_or_url && result.is_empty() {
        Ok(None)
    } else {
        Ok(Some(result))
    }
}

/// Resolve only absolute paths or executable names found in PATH.
pub fn resolve_executable(command: &str) -> Option<PathBuf> {
    let path = Path::new(command);
    if path.is_absolute() {
        return executable_file(path).then(|| path.to_path_buf());
    }
    if command.contains('/') {
        return None;
    }

    env::split_paths(&env::var_os("PATH")?)
        .filter(|directory| !directory.as_os_str().is_empty())
        .map(|directory| directory.join(command))
        .find(|candidate| executable_file(candidate))
}

fn executable_file(path: &Path) -> bool {
    fs::metadata(path)
        .map(|metadata| metadata.is_file() && metadata.permissions().mode() & 0o111 != 0)
        .unwrap_or(false)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{
        fs,
        os::unix::fs::PermissionsExt,
        time::{SystemTime, UNIX_EPOCH},
    };

    struct TestExecutable(PathBuf);

    impl TestExecutable {
        fn new() -> Self {
            let nonce = SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .unwrap()
                .as_nanos();
            let path = env::temp_dir().join(format!("mrx-exec-{}-{nonce}", std::process::id()));
            fs::write(&path, "#!/bin/sh\n").unwrap();
            fs::set_permissions(&path, fs::Permissions::from_mode(0o755)).unwrap();
            Self(path)
        }
    }

    impl Drop for TestExecutable {
        fn drop(&mut self) {
            let _ = fs::remove_file(&self.0);
        }
    }

    #[test]
    fn expands_quoted_arguments_and_single_argument_field_codes() {
        let executable = TestExecutable::new();
        let files = vec![PathBuf::from("/tmp/file with spaces.txt")];
        let urls = vec!["https://example.test/item".to_owned()];
        let desktop_file = PathBuf::from("/tmp/example.desktop");
        let context = ExecContext {
            application_name: "Example App",
            icon: Some("example-icon"),
            desktop_file: &desktop_file,
            files: &files,
            urls: &urls,
        };
        let exec = format!(
            "\"{}\" --name \"%c\" --file %f --url %u %i %%",
            executable.0.display()
        );
        let argv = expand_exec(&exec, &context).unwrap();
        let values = argv
            .iter()
            .map(|value| value.to_string_lossy().into_owned())
            .collect::<Vec<_>>();
        assert_eq!(values[0], executable.0.to_string_lossy());
        assert_eq!(
            &values[1..],
            [
                "--name",
                "Example App",
                "--file",
                "/tmp/file with spaces.txt",
                "--url",
                "https://example.test/item",
                "--icon",
                "example-icon",
                "%",
            ]
        );
    }

    #[test]
    fn expands_multi_argument_codes_and_rejects_shell_metacharacters() {
        let executable = TestExecutable::new();
        let files = vec![PathBuf::from("/tmp/one"), PathBuf::from("/tmp/two")];
        let urls = vec!["https://one.test".to_owned(), "https://two.test".to_owned()];
        let desktop_file = PathBuf::from("/tmp/example.desktop");
        let context = ExecContext {
            application_name: "Example",
            icon: None,
            desktop_file: &desktop_file,
            files: &files,
            urls: &urls,
        };
        let argv = expand_exec(&format!("{} %F %U", executable.0.display()), &context).unwrap();
        assert_eq!(argv.len(), 5);
        assert!(expand_exec(
            &format!("{}; touch /tmp/mrx-test", executable.0.display()),
            &context
        )
        .is_err());
        assert!(expand_exec(&format!("{} %Z", executable.0.display()), &context).is_err());
        assert!(expand_exec(&format!("{} %F/embedded", executable.0.display()), &context).is_err());
    }

    #[test]
    fn rejects_unterminated_quotes_and_relative_executable_paths() {
        assert!(tokenize("\"unterminated").is_err());
        assert!(tokenize("app; touch file").is_err());
        assert!(resolve_executable("./relative-app").is_none());
    }
}
