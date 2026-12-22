///|
/// A JSON-compatible scalar or container value. Floating point numbers are
/// intentionally excluded; use integer cents or a decimal string for money.
#derive(Eq, Debug)
pub(all) enum Value {
  Null
  BoolVal(Bool)
  IntVal(Int64)
  StrVal(String)
  ArrVal(Array[Value])
  ObjVal(Map[String, Value])
}

///|
/// Stable lowercase name used in diagnostics and reports.
pub fn Value::kind(self : Value) -> String {
  match self {
    Null => "null"
    BoolVal(_) => "bool"
    IntVal(_) => "int"
    StrVal(_) => "string"
    ArrVal(_) => "array"
    ObjVal(_) => "object"
  }
}

///|
pub fn Value::is_scalar(self : Value) -> Bool {
  match self {
    ArrVal(_) => false
    ObjVal(_) => false
    _ => true
  }
}

///|
pub fn Value::as_bool(self : Value) -> Bool? {
  match self {
    BoolVal(value) => Some(value)
    _ => None
  }
}

///|
pub fn Value::as_int(self : Value) -> Int64? {
  match self {
    IntVal(value) => Some(value)
    _ => None
  }
}

///|
pub fn Value::as_string(self : Value) -> String? {
  match self {
    StrVal(value) => Some(value)
    _ => None
  }
}

///|
pub fn Value::as_array(self : Value) -> Array[Value]? {
  match self {
    ArrVal(value) => Some(value)
    _ => None
  }
}

///|
pub fn Value::as_object(self : Value) -> Map[String, Value]? {
  match self {
    ObjVal(value) => Some(value)
    _ => None
  }
}

///|
/// Read a top-level field, returning None for missing keys or non-objects.
pub fn Value::field(self : Value, key : String) -> Value? {
  match self {
    ObjVal(fields) => fields.get(key)
    _ => None
  }
}
