///|
/// Failure categories while loading a JSON value file for record input.
#derive(Eq, Debug)
pub(all) enum ValueFileError {
  ValueFileMissing(String)
  ValueFileIo(String)
  ValueFileJson(String, JsonError)
}

///|
pub fn ValueFileError::code(self : ValueFileError) -> String {
  match self {
    ValueFileMissing(_) => "VALUE_FILE_MISSING"
    ValueFileIo(_) => "VALUE_FILE_IO"
    ValueFileJson(_, _) => "VALUE_FILE_JSON"
  }
}

///|
pub fn ValueFileError::message(self : ValueFileError) -> String {
  match self {
    ValueFileMissing(path) => "value file not found: " + path
    ValueFileIo(message) => message
    ValueFileJson(path, error) =>
      "invalid JSON in \"" +
      path +
      "\" at offset " +
      error.offset.to_string() +
      ": " +
      error.message
  }
}

///|
/// Return the offending input path when it is carried by the error variant.
/// I/O failures already include path context in their message.
pub fn ValueFileError::path(self : ValueFileError) -> String? {
  match self {
    ValueFileMissing(path) => Some(path)
    ValueFileIo(_) => None
    ValueFileJson(path, _) => Some(path)
  }
}

///|
/// True when the requested value file does not exist.
pub fn ValueFileError::is_missing(self : ValueFileError) -> Bool {
  match self {
    ValueFileMissing(_) => true
    ValueFileIo(_) | ValueFileJson(_, _) => false
  }
}

///|
/// Read a UTF-8 JSON file and parse it into a FieldTrail Value. Missing
/// files, read failures, syntax errors, and unsupported values such as
/// floating-point numbers are reported separately with no partial data.
pub async fn read_value_file(path : String) -> Result[Value, ValueFileError] {
  let exists = Ok(@fs.exists(path)) catch {
    error => Err("failed to check \"" + path + "\": " + error.to_string())
  }
  match exists {
    Err(message) => return Err(ValueFileIo(message))
    Ok(false) => return Err(ValueFileMissing(path))
    Ok(true) => ()
  }
  let text = match read_file_text(path) {
    Ok(text) => text
    Err(message) => return Err(ValueFileIo(message))
  }
  match parse_json(text) {
    Ok(value) => Ok(value)
    Err(error) => Err(ValueFileJson(path, error))
  }
}
