//! XDG Desktop Entry discovery for the MRX application catalog.
//!
//! This module is deliberately independent of Qt and X11. It discovers and
//! validates menu-visible application metadata; launching is a separate,
//! stricter stage and must never interpret Exec through a shell.

use std::{
    collections::BTreeMap,
    env,
    fs,
    os::unix::fs::PermissionsExt,
    path::{Path, PathBuf},
};

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ApplicationEntry {
    pub desktop_file_id: String,
    pub desktop_file: PathBuf,
    pub name: String,
    pub generic_name: Option<String>,
    pub comment: Option<String>,
    pub icon: Option<String>,
    pub exec: String,
    pub try_exec: Option<String>,
    pub terminal: bool,
    pub categories: Vec<String>,
    pub keywords: Vec<String>,
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct ApplicationCatalog {
    pub entries: Vec<ApplicationEntry>,
    /// Non-fatal malformed or unreadable entries, retained for diagnostics.
    pub diagnostics: Vec<String>,
}

/// Discover applications using the XDG data-home/data-dirs precedence rules.
pub fn discover_applications() -> ApplicationCatalog {
    let home = env::var_os("XDG_DATA_HOME")
        .map(PathBuf::from)
        .or_else(|| env::var_os("HOME").map(|home| PathBuf::from(home).join(".local/share")))
        .unwrap_or_else(|| PathBuf::from(".local/share"));

    let data_dirs = env::var_os("XDG_DATA_DIRS")
        .unwrap_or_else(|| "/usr/local/share:/usr/share".into());
    let mut roots = vec![home.join("applications")];
    roots.extend(env::split_paths(&data_dirs).map(|dir| dir.join("applications")));

    let desktops = env::var("XDG_CURRENT_DESKTOP")
        .unwrap_or_default()
        .split(':')
        .filter(|value| !value.is_empty())
        .map(str::to_owned)
        .collect::<Vec<_>>();

    discover_from_dirs(&roots, &desktops)
}

/// Discover from explicit application roots. Earlier roots take precedence.
pub fn discover_from_dirs(roots: &[PathBuf], current_desktops: &[String]) -> ApplicationCatalog {
    let mut selected: BTreeMap<String, Option<ApplicationEntry>> = BTreeMap::new();
    let mut diagnostics = Vec::new();

    for root in roots {
        if !root.is_dir() {
            continue;
        }
        let mut files = Vec::new();
        collect_desktop_files(root, root, &mut files, &mut diagnostics);
        files.sort();

        for (path, id) in files {
            // A Hidden entry is a tombstone: it suppresses a lower-precedence
            // file with the same desktop-file ID.
            if selected.contains_key(&id) {
                continue;
            }
            match parse_desktop_file(&path, &id, current_desktops) {
                Ok(entry) => {
                    selected.insert(id, entry);
                }
                Err(error) => {
                    diagnostics.push(format!("{}: {error:#}", path.display()));
                    // Invalid high-precedence files do not mask valid lower
                    // entries; only a successfully parsed Hidden entry does.
                }
            }
        }
    }

    let mut entries = selected.into_values().flatten().collect::<Vec<_>>();
    entries.sort_by(|left, right| {
        left.name
            .to_lowercase()
            .cmp(&right.name.to_lowercase())
            .then_with(|| left.desktop_file_id.cmp(&right.desktop_file_id))
    });
    ApplicationCatalog {
        entries,
        diagnostics,
    }
}

fn collect_desktop_files(
    root: &Path,
    directory: &Path,
    output: &mut Vec<(PathBuf, String)>,
    diagnostics: &mut Vec<String>,
) {
    let read_dir = match fs::read_dir(directory) {
        Ok(entries) => entries,
        Err(error) => {
            diagnostics.push(format!("{}: {error}", directory.display()));
            return;
        }
    };

    for item in read_dir {
        let item = match item {
            Ok(item) => item,
            Err(error) => {
                diagnostics.push(format!("{}: {error}", directory.display()));
                continue;
            }
        };
        let path = item.path();
        let metadata = match fs::symlink_metadata(&path) {
            Ok(metadata) => metadata,
            Err(error) => {
                diagnostics.push(format!("{}: {error}", path.display()));
                continue;
            }
        };

        // Do not follow symlinks while traversing untrusted menu directories.
        if metadata.file_type().is_symlink() {
            continue;
        }
        if metadata.is_dir() {
            collect_desktop_files(root, &path, output, diagnostics);
        } else if metadata.is_file()
            && path.extension().is_some_and(|extension| extension == "desktop")
        {
            if let Ok(relative) = path.strip_prefix(root) {
                let id = relative
                    .to_string_lossy()
                    .replace(std::path::MAIN_SEPARATOR, "-");
                output.push((path, id));
            }
        }
    }
}

fn parse_desktop_file(
    path: &Path,
    desktop_file_id: &str,
    current_desktops: &[String],
) -> anyhow::Result<Option<ApplicationEntry>> {
    let metadata = fs::symlink_metadata(path)?;
    anyhow::ensure!(
        metadata.is_file() && !metadata.file_type().is_symlink(),
        "desktop entry is not a regular file"
    );
    let contents = fs::read_to_string(path)?;
    let keys = parse_key_file(&contents)?;

    anyhow::ensure!(
        keys.get("Type").is_some_and(|value| value == "Application"),
        "Type must be Application"
    );

    if parse_boolean(keys.get("Hidden"))? {
        return Ok(None);
    }
    if parse_boolean(keys.get("NoDisplay"))? {
        return Ok(None);
    }

    let only_show_in = parse_list(keys.get("OnlyShowIn"))?;
    let not_show_in = parse_list(keys.get("NotShowIn"))?;
    if !only_show_in.is_empty()
        && !current_desktops.iter().any(|desktop| only_show_in.contains(desktop))
    {
        return Ok(None);
    }
    if current_desktops
        .iter()
        .any(|desktop| not_show_in.contains(desktop))
    {
        return Ok(None);
    }

    let try_exec = keys.get("TryExec").cloned().filter(|value| !value.is_empty());
    if let Some(command) = try_exec.as_deref() {
        if resolve_executable(command).is_none() {
            return Ok(None);
        }
    }

    let name = localized_value(&keys, "Name")
        .filter(|value| !value.trim().is_empty())
        .ok_or_else(|| anyhow::anyhow!("missing Name"))?;
    let exec = keys
        .get("Exec")
        .filter(|value| !value.trim().is_empty())
        .cloned()
        .ok_or_else(|| anyhow::anyhow!("missing Exec"))?;

    Ok(Some(ApplicationEntry {
        desktop_file_id: desktop_file_id.to_owned(),
        desktop_file: path.to_path_buf(),
        name,
        generic_name: localized_value(&keys, "GenericName"),
        comment: localized_value(&keys, "Comment"),
        icon: keys.get("Icon").cloned().filter(|value| !value.is_empty()),
        exec,
        try_exec,
        terminal: parse_boolean(keys.get("Terminal"))?,
        categories: parse_list(keys.get("Categories"))?,
        keywords: localized_list(&keys, "Keywords"),
    }))
}

fn parse_key_file(contents: &str) -> anyhow::Result<BTreeMap<String, String>> {
    let mut values = BTreeMap::new();
    let mut in_desktop_entry = false;
    let mut found_group = false;

    for (line_number, raw_line) in contents.lines().enumerate() {
        let line = raw_line.trim();
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        if line.starts_with('[') && line.ends_with(']') {
            in_desktop_entry = line == "[Desktop Entry]";
            found_group |= in_desktop_entry;
            continue;
        }
        if !in_desktop_entry {
            continue;
        }
        let (key, value) = line.split_once('=').ok_or_else(|| {
            anyhow::anyhow!("line {} has no '=' separator", line_number + 1)
        })?;
        let key = key.trim();
        anyhow::ensure!(
            !key.is_empty()
                && key.bytes().all(|byte| {
                    byte.is_ascii_alphanumeric() || matches!(byte, b'[' | b']' | b'_' | b'@' | b'.' | b'-')
                }),
            "line {} has an invalid key",
            line_number + 1
        );
        // Exec has its own quoting/escaping grammar. Preserve it verbatim for
        // the dedicated argv parser instead of applying string-value escapes.
        let value = if key == "Exec" {
            value.trim().to_owned()
        } else {
            unescape_string(value.trim())?
        };
        values.insert(key.to_owned(), value);
    }

    anyhow::ensure!(found_group, "missing [Desktop Entry] group");
    Ok(values)
}

fn unescape_string(value: &str) -> anyhow::Result<String> {
    let mut output = String::with_capacity(value.len());
    let mut chars = value.chars();
    while let Some(character) = chars.next() {
        if character != '\\' {
            output.push(character);
            continue;
        }
        let escaped = chars.next().ok_or_else(|| anyhow::anyhow!("trailing escape"))?;
        output.push(match escaped {
            's' => ' ',
            'n' => '\n',
            't' => '\t',
            'r' => '\r',
            '\\' => '\\',
            other => anyhow::bail!("invalid string escape: \\{other}"),
        });
    }
    Ok(output)
}

fn locale_candidates() -> Vec<String> {
    let locale = env::var("LC_MESSAGES")
        .or_else(|_| env::var("LANG"))
        .unwrap_or_default();
    let locale = locale.split('.').next().unwrap_or("").split('@').next().unwrap_or("");
    let mut candidates = Vec::new();
    if !locale.is_empty() {
        candidates.push(locale.to_owned());
        if let Some((language, _territory)) = locale.split_once('_') {
            candidates.push(language.to_owned());
        }
    }
    candidates
}

fn localized_value(keys: &BTreeMap<String, String>, key: &str) -> Option<String> {
    for locale in locale_candidates() {
        if let Some(value) = keys.get(&format!("{key}[{locale}]")) {
            return Some(value.clone());
        }
    }
    keys.get(key).cloned()
}

fn localized_list(keys: &BTreeMap<String, String>, key: &str) -> Vec<String> {
    locale_candidates()
        .into_iter()
        .find_map(|locale| keys.get(&format!("{key}[{locale}]")))
        .or_else(|| keys.get(key))
        .map(|value| split_semicolon_list(value))
        .unwrap_or_default()
}

fn parse_list(value: Option<&String>) -> anyhow::Result<Vec<String>> {
    Ok(value.map(|value| split_semicolon_list(value)).unwrap_or_default())
}

fn split_semicolon_list(value: &str) -> Vec<String> {
    value
        .split(';')
        .filter(|item| !item.is_empty())
        .map(str::to_owned)
        .collect()
}

fn parse_boolean(value: Option<&String>) -> anyhow::Result<bool> {
    match value.map(String::as_str) {
        None | Some("false") => Ok(false),
        Some("true") => Ok(true),
        Some(other) => anyhow::bail!("invalid boolean value: {other}"),
    }
}

/// Resolve a command name using PATH, or validate an absolute executable path.
pub fn resolve_executable(command: &str) -> Option<PathBuf> {
    let candidate = Path::new(command);
    if candidate.components().count() > 1 || candidate.is_absolute() {
        return is_executable(candidate).then(|| candidate.to_path_buf());
    }

    env::split_paths(&env::var_os("PATH")?)
        .map(|directory| directory.join(command))
        .find(|path| is_executable(path))
}

/// Context used to expand Desktop Entry Exec field codes into argv.
///
/// The resulting arguments are passed directly to std::process::Command. This
/// function never invokes a shell and never performs shell expansion.
#[derive(Debug, Clone)]
pub struct ExecContext<'a> {
    pub name: &'a str,
    pub icon: Option<&'a str>,
    pub desktop_file: &'a Path,
    pub files: &'a [PathBuf],
    pub urls: &'a [String],
}

/// Parse an Exec value and expand the supported Desktop Entry field codes.
pub fn expand_exec(exec: &str, context: &ExecContext<'_>) -> anyhow::Result<Vec<std::ffi::OsString>> {
    let tokens = tokenize_exec(exec)?;
    anyhow::ensure!(!tokens.is_empty(), "Exec contains no command");

    let mut arguments = Vec::new();
    for token in tokens {
        match token.as_str() {
            "%F" => arguments.extend(context.files.iter().map(|path| path.as_os_str().to_owned())),
            "%U" => arguments.extend(context.urls.iter().map(std::ffi::OsString::from)),
            "%i" => {
                if let Some(icon) = context.icon.filter(|icon| !icon.is_empty()) {
                    arguments.push("--icon".into());
                    arguments.push(icon.into());
                }
            }
            _ => {
                if let Some(expanded) = expand_single_token(&token, context)? {
                    arguments.push(expanded.into());
                }
            }
        }
    }

    anyhow::ensure!(!arguments.is_empty(), "Exec expansion removed the command");
    let command = arguments[0]
        .to_str()
        .ok_or_else(|| anyhow::anyhow!("command name is not valid UTF-8"))?;
    let resolved = resolve_executable(command)
        .ok_or_else(|| anyhow::anyhow!("command is not executable or not found in PATH: {command}"))?;
    arguments[0] = resolved.into_os_string();
    Ok(arguments)
}

fn tokenize_exec(exec: &str) -> anyhow::Result<Vec<String>> {
    let mut tokens = Vec::new();
    let mut token = String::new();
    let mut quoted = false;
    let mut started = false;
    let mut chars = exec.chars().peekable();

    while let Some(character) = chars.next() {
        match character {
            '"' => {
                quoted = !quoted;
                started = true;
            }
            '\\' => {
                let escaped = chars.next().ok_or_else(|| anyhow::anyhow!("Exec ends with an escape"))?;
                let allowed = if quoted {
                    matches!(escaped, '"' | '\\' | '
    fs::metadata(path)
        .map(|metadata| {
            metadata.is_file() && metadata.permissions().mode() & 0o111 != 0
        })
        .unwrap_or(false)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{fs, os::unix::fs::PermissionsExt, time::{SystemTime, UNIX_EPOCH}};

    struct TestTree(PathBuf);

    impl TestTree {
        fn new() -> Self {
            let nonce = SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_nanos();
            let root = env::temp_dir().join(format!("mrx-app-catalog-{}-{nonce}", std::process::id()));
            fs::create_dir_all(&root).unwrap();
            Self(root)
        }

        fn write(&self, relative: &str, contents: &str) {
            let path = self.0.join(relative);
            fs::create_dir_all(path.parent().unwrap()).unwrap();
            fs::write(path, contents).unwrap();
        }
    }

    impl Drop for TestTree {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    const ENTRY: &str = "[Desktop Entry]\nType=Application\nName=Example App\nExec=example-app\nIcon=example\nCategories=Utility;Development;\n";

    #[test]
    fn discovers_menu_visible_entries_and_builds_nested_ids() {
        let tree = TestTree::new();
        tree.write("applications/Utilities/example.desktop", ENTRY);
        let catalog = discover_from_dirs(&[tree.0.join("applications")], &[]);
        assert_eq!(catalog.entries.len(), 1);
        assert_eq!(catalog.entries[0].desktop_file_id, "Utilities-example.desktop");
        assert_eq!(catalog.entries[0].name, "Example App");
        assert_eq!(catalog.entries[0].categories, ["Utility", "Development"]);
    }

    #[test]
    fn earlier_roots_win_duplicate_desktop_file_ids() {
        let tree = TestTree::new();
        tree.write("first/app.desktop", &ENTRY.replace("Example App", "First"));
        tree.write("second/app.desktop", &ENTRY.replace("Example App", "Second"));
        let catalog = discover_from_dirs(
            &[tree.0.join("first"), tree.0.join("second")],
            &[],
        );
        assert_eq!(catalog.entries.len(), 1);
        assert_eq!(catalog.entries[0].name, "First");
    }

    #[test]
    fn hidden_entry_masks_lower_precedence_duplicate() {
        let tree = TestTree::new();
        tree.write("first/app.desktop", "[Desktop Entry]\nType=Application\nHidden=true\n");
        tree.write("second/app.desktop", ENTRY);
        let catalog = discover_from_dirs(
            &[tree.0.join("first"), tree.0.join("second")],
            &[],
        );
        assert!(catalog.entries.is_empty());
    }

    #[test]
    fn respects_no_display_and_desktop_visibility() {
        let tree = TestTree::new();
        tree.write("applications/hidden.desktop", &ENTRY.replace(
            "Categories=", "NoDisplay=true\nCategories=",
        ));
        tree.write("applications/only.desktop", &ENTRY.replace(
            "Categories=", "OnlyShowIn=GNOME;\nCategories=",
        ));
        tree.write("applications/not.desktop", &ENTRY.replace(
            "Categories=", "NotShowIn=GNOME;\nCategories=",
        ));
        let catalog = discover_from_dirs(
            &[tree.0.join("applications")],
            &["KDE".to_owned()],
        );
        assert_eq!(catalog.entries.len(), 1);
        assert!(catalog.entries.iter().any(|entry| entry.desktop_file_id == "not.desktop"));
        assert!(!catalog.entries.iter().any(|entry| entry.desktop_file_id == "hidden.desktop"));
    }

    #[test]
    fn rejects_malformed_boolean_and_missing_desktop_entry_group() {
        let tree = TestTree::new();
        tree.write("applications/bad.desktop", "[Desktop Entry]\nType=Application\nName=Bad\nExec=bad\nTerminal=maybe\n");
        tree.write("applications/group.desktop", "Name=No group\n");
        let catalog = discover_from_dirs(&[tree.0.join("applications")], &[]);
        assert!(catalog.entries.is_empty());
        assert_eq!(catalog.diagnostics.len(), 2);
    }

    #[test]
    fn decodes_desktop_string_escapes() {
        assert_eq!(unescape_string(r"Hello\sWorld\nNext").unwrap(), "Hello World\nNext");
        assert!(unescape_string(r"bad\q").is_err());
    }

    #[test]
    fn preserves_exec_grammar_and_accepts_locale_key_modifiers() {
        let parsed = parse_key_file(
            "[Desktop Entry]\nType=Application\nName=Base\nName[sr@latin]=Localized\nExec=example\\\\ app %c\n",
        ).unwrap();
        assert_eq!(parsed.get("Exec").unwrap(), r"example\\ app %c");
        assert_eq!(parsed.get("Name[sr@latin]").unwrap(), "Localized");
    }

    #[test]
    fn expands_exec_field_codes_without_shell_interpretation() {
        let tree = TestTree::new();
        let executable = tree.0.join("launcher");
        fs::write(&executable, "#!/bin/sh\\n").unwrap();
        fs::set_permissions(&executable, fs::Permissions::from_mode(0o755)).unwrap();
        let files = vec![PathBuf::from("/tmp/input file.txt")];
        let urls = vec!["https://example.test/item".to_owned()];
        let desktop_file = tree.0.join("example.desktop");
        let context = ExecContext {
            name: "Example App",
            icon: Some("example-icon"),
            desktop_file: &desktop_file,
            files: &files,
            urls: &urls,
        };
        let exec = format!(
            "\"{}\" --title \"%c\" --file %f --url %u %i %%",
            executable.display()
        );
        let argv = expand_exec(&exec, &context).unwrap();
        let values = argv.iter().map(|value| value.to_string_lossy().into_owned()).collect::<Vec<_>>();
        assert_eq!(values[0], executable.to_string_lossy());
        assert_eq!(&values[1..], [
            "--title",
            "Example App",
            "--file",
            "/tmp/input file.txt",
            "--url",
            "https://example.test/item",
            "--icon",
            "example-icon",
            "%",
        ]);
    }

    #[test]
    fn expands_multi_argument_codes_and_rejects_shell_syntax() {
        let tree = TestTree::new();
        let executable = tree.0.join("launcher");
        fs::write(&executable, "#!/bin/sh\\n").unwrap();
        fs::set_permissions(&executable, fs::Permissions::from_mode(0o755)).unwrap();
        let files = vec![PathBuf::from("/tmp/one"), PathBuf::from("/tmp/two")];
        let urls = vec!["https://one.test".to_owned(), "https://two.test".to_owned()];
        let desktop_file = tree.0.join("example.desktop");
        let context = ExecContext {
            name: "Example",
            icon: None,
            desktop_file: &desktop_file,
            files: &files,
            urls: &urls,
        };
        let argv = expand_exec(
            &format!("{} %F %U", executable.display()),
            &context,
        ).unwrap();
        assert_eq!(argv.len(), 5);
        assert_eq!(argv[1].to_string_lossy(), "/tmp/one");
        assert_eq!(argv[2].to_string_lossy(), "/tmp/two");
        assert_eq!(argv[3].to_string_lossy(), "https://one.test");
        assert_eq!(argv[4].to_string_lossy(), "https://two.test");
        assert!(expand_exec(&format!("{}; touch /tmp/pwned", executable.display()), &context).is_err());
        assert!(expand_exec(&format!("{} %Z", executable.display()), &context).is_err());
    }

    #[test]
    fn resolves_only_executable_files() {
        let tree = TestTree::new();
        let executable = tree.0.join("app");
        fs::write(&executable, "#!/bin/sh\n").unwrap();
        fs::set_permissions(&executable, fs::Permissions::from_mode(0o755)).unwrap();
        assert_eq!(resolve_executable(executable.to_str().unwrap()), Some(executable));
        assert!(resolve_executable(tree.0.to_str().unwrap()).is_none());
    }
}
 | '\u{60}')
                } else {
                    escaped.is_ascii_whitespace()
                        || matches!(escaped, '"' | '\'' | '\\' | '>' | '<' | '~' | '|' | '&' | ';' | '
    fs::metadata(path)
        .map(|metadata| {
            metadata.is_file() && metadata.permissions().mode() & 0o111 != 0
        })
        .unwrap_or(false)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{fs, os::unix::fs::PermissionsExt, time::{SystemTime, UNIX_EPOCH}};

    struct TestTree(PathBuf);

    impl TestTree {
        fn new() -> Self {
            let nonce = SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_nanos();
            let root = env::temp_dir().join(format!("mrx-app-catalog-{}-{nonce}", std::process::id()));
            fs::create_dir_all(&root).unwrap();
            Self(root)
        }

        fn write(&self, relative: &str, contents: &str) {
            let path = self.0.join(relative);
            fs::create_dir_all(path.parent().unwrap()).unwrap();
            fs::write(path, contents).unwrap();
        }
    }

    impl Drop for TestTree {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    const ENTRY: &str = "[Desktop Entry]\nType=Application\nName=Example App\nExec=example-app\nIcon=example\nCategories=Utility;Development;\n";

    #[test]
    fn discovers_menu_visible_entries_and_builds_nested_ids() {
        let tree = TestTree::new();
        tree.write("applications/Utilities/example.desktop", ENTRY);
        let catalog = discover_from_dirs(&[tree.0.join("applications")], &[]);
        assert_eq!(catalog.entries.len(), 1);
        assert_eq!(catalog.entries[0].desktop_file_id, "Utilities-example.desktop");
        assert_eq!(catalog.entries[0].name, "Example App");
        assert_eq!(catalog.entries[0].categories, ["Utility", "Development"]);
    }

    #[test]
    fn earlier_roots_win_duplicate_desktop_file_ids() {
        let tree = TestTree::new();
        tree.write("first/app.desktop", &ENTRY.replace("Example App", "First"));
        tree.write("second/app.desktop", &ENTRY.replace("Example App", "Second"));
        let catalog = discover_from_dirs(
            &[tree.0.join("first"), tree.0.join("second")],
            &[],
        );
        assert_eq!(catalog.entries.len(), 1);
        assert_eq!(catalog.entries[0].name, "First");
    }

    #[test]
    fn hidden_entry_masks_lower_precedence_duplicate() {
        let tree = TestTree::new();
        tree.write("first/app.desktop", "[Desktop Entry]\nType=Application\nHidden=true\n");
        tree.write("second/app.desktop", ENTRY);
        let catalog = discover_from_dirs(
            &[tree.0.join("first"), tree.0.join("second")],
            &[],
        );
        assert!(catalog.entries.is_empty());
    }

    #[test]
    fn respects_no_display_and_desktop_visibility() {
        let tree = TestTree::new();
        tree.write("applications/hidden.desktop", &ENTRY.replace(
            "Categories=", "NoDisplay=true\nCategories=",
        ));
        tree.write("applications/only.desktop", &ENTRY.replace(
            "Categories=", "OnlyShowIn=GNOME;\nCategories=",
        ));
        tree.write("applications/not.desktop", &ENTRY.replace(
            "Categories=", "NotShowIn=GNOME;\nCategories=",
        ));
        let catalog = discover_from_dirs(
            &[tree.0.join("applications")],
            &["KDE".to_owned()],
        );
        assert_eq!(catalog.entries.len(), 1);
        assert!(catalog.entries.iter().any(|entry| entry.desktop_file_id == "not.desktop"));
        assert!(!catalog.entries.iter().any(|entry| entry.desktop_file_id == "hidden.desktop"));
    }

    #[test]
    fn rejects_malformed_boolean_and_missing_desktop_entry_group() {
        let tree = TestTree::new();
        tree.write("applications/bad.desktop", "[Desktop Entry]\nType=Application\nName=Bad\nExec=bad\nTerminal=maybe\n");
        tree.write("applications/group.desktop", "Name=No group\n");
        let catalog = discover_from_dirs(&[tree.0.join("applications")], &[]);
        assert!(catalog.entries.is_empty());
        assert_eq!(catalog.diagnostics.len(), 2);
    }

    #[test]
    fn decodes_desktop_string_escapes() {
        assert_eq!(unescape_string(r"Hello\sWorld\nNext").unwrap(), "Hello World\nNext");
        assert!(unescape_string(r"bad\q").is_err());
    }

    #[test]
    fn preserves_exec_grammar_and_accepts_locale_key_modifiers() {
        let parsed = parse_key_file(
            "[Desktop Entry]\nType=Application\nName=Base\nName[sr@latin]=Localized\nExec=example\\\\ app %c\n",
        ).unwrap();
        assert_eq!(parsed.get("Exec").unwrap(), r"example\\ app %c");
        assert_eq!(parsed.get("Name[sr@latin]").unwrap(), "Localized");
    }

    #[test]
    fn resolves_only_executable_files() {
        let tree = TestTree::new();
        let executable = tree.0.join("app");
        fs::write(&executable, "#!/bin/sh\n").unwrap();
        fs::set_permissions(&executable, fs::Permissions::from_mode(0o755)).unwrap();
        assert_eq!(resolve_executable(executable.to_str().unwrap()), Some(executable));
        assert!(resolve_executable(tree.0.to_str().unwrap()).is_none());
    }
}
 | '*' | '?' | '#' | '(' | ')' | '\u{60}')
                };
                anyhow::ensure!(allowed, "invalid Exec escape: \\{escaped}");
                token.push(escaped);
                started = true;
            }
            character if character.is_ascii_whitespace() && !quoted => {
                if started {
                    tokens.push(std::mem::take(&mut token));
                    started = false;
                }
            }
            character if !quoted && matches!(character, '\'' | '>' | '<' | '~' | '|' | '&' | ';' | '
    fs::metadata(path)
        .map(|metadata| {
            metadata.is_file() && metadata.permissions().mode() & 0o111 != 0
        })
        .unwrap_or(false)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{fs, os::unix::fs::PermissionsExt, time::{SystemTime, UNIX_EPOCH}};

    struct TestTree(PathBuf);

    impl TestTree {
        fn new() -> Self {
            let nonce = SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_nanos();
            let root = env::temp_dir().join(format!("mrx-app-catalog-{}-{nonce}", std::process::id()));
            fs::create_dir_all(&root).unwrap();
            Self(root)
        }

        fn write(&self, relative: &str, contents: &str) {
            let path = self.0.join(relative);
            fs::create_dir_all(path.parent().unwrap()).unwrap();
            fs::write(path, contents).unwrap();
        }
    }

    impl Drop for TestTree {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    const ENTRY: &str = "[Desktop Entry]\nType=Application\nName=Example App\nExec=example-app\nIcon=example\nCategories=Utility;Development;\n";

    #[test]
    fn discovers_menu_visible_entries_and_builds_nested_ids() {
        let tree = TestTree::new();
        tree.write("applications/Utilities/example.desktop", ENTRY);
        let catalog = discover_from_dirs(&[tree.0.join("applications")], &[]);
        assert_eq!(catalog.entries.len(), 1);
        assert_eq!(catalog.entries[0].desktop_file_id, "Utilities-example.desktop");
        assert_eq!(catalog.entries[0].name, "Example App");
        assert_eq!(catalog.entries[0].categories, ["Utility", "Development"]);
    }

    #[test]
    fn earlier_roots_win_duplicate_desktop_file_ids() {
        let tree = TestTree::new();
        tree.write("first/app.desktop", &ENTRY.replace("Example App", "First"));
        tree.write("second/app.desktop", &ENTRY.replace("Example App", "Second"));
        let catalog = discover_from_dirs(
            &[tree.0.join("first"), tree.0.join("second")],
            &[],
        );
        assert_eq!(catalog.entries.len(), 1);
        assert_eq!(catalog.entries[0].name, "First");
    }

    #[test]
    fn hidden_entry_masks_lower_precedence_duplicate() {
        let tree = TestTree::new();
        tree.write("first/app.desktop", "[Desktop Entry]\nType=Application\nHidden=true\n");
        tree.write("second/app.desktop", ENTRY);
        let catalog = discover_from_dirs(
            &[tree.0.join("first"), tree.0.join("second")],
            &[],
        );
        assert!(catalog.entries.is_empty());
    }

    #[test]
    fn respects_no_display_and_desktop_visibility() {
        let tree = TestTree::new();
        tree.write("applications/hidden.desktop", &ENTRY.replace(
            "Categories=", "NoDisplay=true\nCategories=",
        ));
        tree.write("applications/only.desktop", &ENTRY.replace(
            "Categories=", "OnlyShowIn=GNOME;\nCategories=",
        ));
        tree.write("applications/not.desktop", &ENTRY.replace(
            "Categories=", "NotShowIn=GNOME;\nCategories=",
        ));
        let catalog = discover_from_dirs(
            &[tree.0.join("applications")],
            &["KDE".to_owned()],
        );
        assert_eq!(catalog.entries.len(), 1);
        assert!(catalog.entries.iter().any(|entry| entry.desktop_file_id == "not.desktop"));
        assert!(!catalog.entries.iter().any(|entry| entry.desktop_file_id == "hidden.desktop"));
    }

    #[test]
    fn rejects_malformed_boolean_and_missing_desktop_entry_group() {
        let tree = TestTree::new();
        tree.write("applications/bad.desktop", "[Desktop Entry]\nType=Application\nName=Bad\nExec=bad\nTerminal=maybe\n");
        tree.write("applications/group.desktop", "Name=No group\n");
        let catalog = discover_from_dirs(&[tree.0.join("applications")], &[]);
        assert!(catalog.entries.is_empty());
        assert_eq!(catalog.diagnostics.len(), 2);
    }

    #[test]
    fn decodes_desktop_string_escapes() {
        assert_eq!(unescape_string(r"Hello\sWorld\nNext").unwrap(), "Hello World\nNext");
        assert!(unescape_string(r"bad\q").is_err());
    }

    #[test]
    fn preserves_exec_grammar_and_accepts_locale_key_modifiers() {
        let parsed = parse_key_file(
            "[Desktop Entry]\nType=Application\nName=Base\nName[sr@latin]=Localized\nExec=example\\\\ app %c\n",
        ).unwrap();
        assert_eq!(parsed.get("Exec").unwrap(), r"example\\ app %c");
        assert_eq!(parsed.get("Name[sr@latin]").unwrap(), "Localized");
    }

    #[test]
    fn resolves_only_executable_files() {
        let tree = TestTree::new();
        let executable = tree.0.join("app");
        fs::write(&executable, "#!/bin/sh\n").unwrap();
        fs::set_permissions(&executable, fs::Permissions::from_mode(0o755)).unwrap();
        assert_eq!(resolve_executable(executable.to_str().unwrap()), Some(executable));
        assert!(resolve_executable(tree.0.to_str().unwrap()).is_none());
    }
}
 | '*' | '?' | '#' | '(' | ')' | '\u{60}') => {
                anyhow::bail!("unescaped reserved character in Exec: {character}");
            }
            other => {
                token.push(other);
                started = true;
            }
        }
    }

    anyhow::ensure!(!quoted, "Exec contains an unterminated double quote");
    if started {
        tokens.push(token);
    }
    Ok(tokens)
}

fn expand_single_token(token: &str, context: &ExecContext<'_>) -> anyhow::Result<Option<String>> {
    let mut output = String::new();
    let mut chars = token.chars();
    let mut has_argument_code = false;

    while let Some(character) = chars.next() {
        if character != '%' {
            output.push(character);
            continue;
        }
        let code = chars.next().ok_or_else(|| anyhow::anyhow!("Exec ends with an incomplete field code"))?;
        match code {
            '%' => output.push('%'),
            'c' => output.push_str(context.name),
            'k' => output.push_str(&context.desktop_file.to_string_lossy()),
            'f' => {
                if let Some(path) = context.files.first() {
                    output.push_str(&path.to_string_lossy());
                    has_argument_code = true;
                } else {
                    return Ok(None);
                }
            }
            'u' => {
                if let Some(url) = context.urls.first() {
                    output.push_str(url);
                    has_argument_code = true;
                } else {
                    return Ok(None);
                }
            }
            // Deprecated field codes are ignored by the Desktop Entry spec.
            'd' | 'D' | 'n' | 'N' | 'v' | 'm' => {}
            'F' | 'U' | 'i' => anyhow::bail!("multi-argument field code %{code} must be a standalone Exec argument"),
            other => anyhow::bail!("unsupported Exec field code %{other}"),
        }
    }

    if has_argument_code && output.is_empty() {
        Ok(None)
    } else {
        Ok(Some(output))
    }
}

fn is_executable(path: &Path) -> bool {
    fs::metadata(path)
        .map(|metadata| {
            metadata.is_file() && metadata.permissions().mode() & 0o111 != 0
        })
        .unwrap_or(false)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{fs, os::unix::fs::PermissionsExt, time::{SystemTime, UNIX_EPOCH}};

    struct TestTree(PathBuf);

    impl TestTree {
        fn new() -> Self {
            let nonce = SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_nanos();
            let root = env::temp_dir().join(format!("mrx-app-catalog-{}-{nonce}", std::process::id()));
            fs::create_dir_all(&root).unwrap();
            Self(root)
        }

        fn write(&self, relative: &str, contents: &str) {
            let path = self.0.join(relative);
            fs::create_dir_all(path.parent().unwrap()).unwrap();
            fs::write(path, contents).unwrap();
        }
    }

    impl Drop for TestTree {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    const ENTRY: &str = "[Desktop Entry]\nType=Application\nName=Example App\nExec=example-app\nIcon=example\nCategories=Utility;Development;\n";

    #[test]
    fn discovers_menu_visible_entries_and_builds_nested_ids() {
        let tree = TestTree::new();
        tree.write("applications/Utilities/example.desktop", ENTRY);
        let catalog = discover_from_dirs(&[tree.0.join("applications")], &[]);
        assert_eq!(catalog.entries.len(), 1);
        assert_eq!(catalog.entries[0].desktop_file_id, "Utilities-example.desktop");
        assert_eq!(catalog.entries[0].name, "Example App");
        assert_eq!(catalog.entries[0].categories, ["Utility", "Development"]);
    }

    #[test]
    fn earlier_roots_win_duplicate_desktop_file_ids() {
        let tree = TestTree::new();
        tree.write("first/app.desktop", &ENTRY.replace("Example App", "First"));
        tree.write("second/app.desktop", &ENTRY.replace("Example App", "Second"));
        let catalog = discover_from_dirs(
            &[tree.0.join("first"), tree.0.join("second")],
            &[],
        );
        assert_eq!(catalog.entries.len(), 1);
        assert_eq!(catalog.entries[0].name, "First");
    }

    #[test]
    fn hidden_entry_masks_lower_precedence_duplicate() {
        let tree = TestTree::new();
        tree.write("first/app.desktop", "[Desktop Entry]\nType=Application\nHidden=true\n");
        tree.write("second/app.desktop", ENTRY);
        let catalog = discover_from_dirs(
            &[tree.0.join("first"), tree.0.join("second")],
            &[],
        );
        assert!(catalog.entries.is_empty());
    }

    #[test]
    fn respects_no_display_and_desktop_visibility() {
        let tree = TestTree::new();
        tree.write("applications/hidden.desktop", &ENTRY.replace(
            "Categories=", "NoDisplay=true\nCategories=",
        ));
        tree.write("applications/only.desktop", &ENTRY.replace(
            "Categories=", "OnlyShowIn=GNOME;\nCategories=",
        ));
        tree.write("applications/not.desktop", &ENTRY.replace(
            "Categories=", "NotShowIn=GNOME;\nCategories=",
        ));
        let catalog = discover_from_dirs(
            &[tree.0.join("applications")],
            &["KDE".to_owned()],
        );
        assert_eq!(catalog.entries.len(), 1);
        assert!(catalog.entries.iter().any(|entry| entry.desktop_file_id == "not.desktop"));
        assert!(!catalog.entries.iter().any(|entry| entry.desktop_file_id == "hidden.desktop"));
    }

    #[test]
    fn rejects_malformed_boolean_and_missing_desktop_entry_group() {
        let tree = TestTree::new();
        tree.write("applications/bad.desktop", "[Desktop Entry]\nType=Application\nName=Bad\nExec=bad\nTerminal=maybe\n");
        tree.write("applications/group.desktop", "Name=No group\n");
        let catalog = discover_from_dirs(&[tree.0.join("applications")], &[]);
        assert!(catalog.entries.is_empty());
        assert_eq!(catalog.diagnostics.len(), 2);
    }

    #[test]
    fn decodes_desktop_string_escapes() {
        assert_eq!(unescape_string(r"Hello\sWorld\nNext").unwrap(), "Hello World\nNext");
        assert!(unescape_string(r"bad\q").is_err());
    }

    #[test]
    fn preserves_exec_grammar_and_accepts_locale_key_modifiers() {
        let parsed = parse_key_file(
            "[Desktop Entry]\nType=Application\nName=Base\nName[sr@latin]=Localized\nExec=example\\\\ app %c\n",
        ).unwrap();
        assert_eq!(parsed.get("Exec").unwrap(), r"example\\ app %c");
        assert_eq!(parsed.get("Name[sr@latin]").unwrap(), "Localized");
    }

    #[test]
    fn resolves_only_executable_files() {
        let tree = TestTree::new();
        let executable = tree.0.join("app");
        fs::write(&executable, "#!/bin/sh\n").unwrap();
        fs::set_permissions(&executable, fs::Permissions::from_mode(0o755)).unwrap();
        assert_eq!(resolve_executable(executable.to_str().unwrap()), Some(executable));
        assert!(resolve_executable(tree.0.to_str().unwrap()).is_none());
    }
}
