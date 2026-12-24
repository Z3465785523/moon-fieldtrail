///|
/// Split a filesystem path into its parent directory and final name, accepting
/// both POSIX `/` and Windows `\` separators. Relative paths without a
/// separator use `.` as their parent.
fn path_split_parent(path : String) -> (String, String) {
  let mut last_sep = -1
  for index in 0..<path.length() {
    if path[index] == '/' || path[index] == '\\' {
      last_sep = index
    }
  }
  if last_sep < 0 {
    return (".", path)
  }
  let parent_end = if last_sep == 0 {
    1
  } else if last_sep == 2 && path.length() > 2 && path[1] == ':' {
    3
  } else {
    last_sep
  }
  let parent = path[:parent_end].to_owned()
  let name = path[last_sep + 1:].to_owned()
  (parent, name)
}

///|
/// Join a directory and a file name without producing a doubled separator.
fn path_join_name(dir : String, name : String) -> String {
  if name.is_empty() {
    dir
  } else if dir.has_suffix("/") || dir.has_suffix("\\") {
    dir + name
  } else {
    dir + "/" + name
  }
}

///|
/// Create the parent directory of `path` recursively when it does not exist.
/// A path without a directory component needs no creation. I/O failures are
/// returned as readable messages and leave the caller free to report them.
async fn ensure_parent_directory(path : String) -> Result[Unit, String] {
  let (parent, _) = path_split_parent(path)
  if parent == "." || parent.is_empty() {
    return Ok(())
  }
  let exists = Ok(@fs.exists(parent)) catch {
    error =>
      Err("failed to check directory \"" + parent + "\": " + error.to_string())
  }
  match exists {
    Err(message) => Err(message)
    Ok(true) => Ok(())
    Ok(false) => {
      let created : Result[Unit, String] = try {
        @fs.mkdir(parent, recursive=true)
        Ok(())
      } catch {
        error =>
          Err(
            "failed to create directory \"" +
            parent +
            "\": " +
            error.to_string(),
          )
      }
      created
    }
  }
}
