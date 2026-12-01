mod capture;
mod deletion;
mod export;
mod identity;
mod store;

use rusqlite::Connection;
use std::ffi::{c_char, CStr, CString};
use std::ptr;
use std::sync::Mutex;

pub struct Motor(Mutex<Connection>);

unsafe fn string<'a>(input: *const c_char) -> store::Result<&'a str> {
    if input.is_null() {
        return Err("Missing input".into());
    }
    Ok(CStr::from_ptr(input).to_str()?)
}

fn owned(value: String) -> *mut c_char {
    CString::new(value.replace('\0', "\\0")).unwrap().into_raw()
}

// C contract is declared in ios/Motor/Motor.h. Contain unwinding at the ABI boundary.
unsafe fn bridge<T>(
    error: *mut *mut c_char,
    body: impl FnOnce() -> store::Result<*mut T>,
) -> *mut T {
    match std::panic::catch_unwind(std::panic::AssertUnwindSafe(body)) {
        Ok(Ok(value)) => value,
        failure => {
            if !error.is_null() {
                let message = match failure {
                    Ok(Err(e)) => e.to_string(),
                    _ => "Internal motor error".into(),
                };
                *error = owned(message);
            }
            ptr::null_mut()
        }
    }
}

/// # Safety
/// `path` is NUL-terminated UTF-8. `error` points to a null-initialized error pointer.
#[no_mangle]
pub unsafe extern "C" fn unbuilt_open(path: *const c_char, error: *mut *mut c_char) -> *mut Motor {
    bridge(error, || {
        Ok(Box::into_raw(Box::new(Motor(Mutex::new(store::open(
            string(path)?,
        )?)))))
    })
}

/// # Safety
/// `motor` is an open handle, `request` is a NUL-terminated JSON string, and
/// `error` points to a null-initialized pointer. Free output and errors with `unbuilt_free`.
#[no_mangle]
pub unsafe extern "C" fn unbuilt_command(
    motor: *mut Motor,
    request: *const c_char,
    error: *mut *mut c_char,
) -> *mut c_char {
    bridge(error, || {
        let motor = motor.as_ref().ok_or("Missing motor")?;
        let cmd = serde_json::from_str(string(request)?)?;
        let mut db = motor.0.lock().map_err(|_| "Motor lock failed")?;
        Ok(owned(serde_json::to_string(&store::run(&mut db, cmd)?)?))
    })
}

/// # Safety
/// Same handle, request and error ownership as `unbuilt_command`. `bytes` is a
/// readable buffer of `length` bytes kept alive until this call returns.
#[no_mangle]
pub unsafe extern "C" fn unbuilt_capture(
    motor: *mut Motor,
    request: *const c_char,
    bytes: *const u8,
    length: usize,
    error: *mut *mut c_char,
) -> *mut c_char {
    bridge(error, || {
        let motor = motor.as_ref().ok_or("Missing motor")?;
        if bytes.is_null() || length == 0 {
            return Err("Empty original".into());
        }
        let input = std::slice::from_raw_parts(bytes, length);
        #[derive(serde::Deserialize)]
        #[serde(rename_all = "camelCase")]
        struct CaptureRequest {
            #[serde(flatten)]
            capture: capture::Capture,
            expected_revision: Option<i64>,
        }
        let request: CaptureRequest = serde_json::from_str(string(request)?)?;
        let mut db = motor.0.lock().map_err(|_| "Motor lock failed")?;
        if let Some(expected) = request.expected_revision {
            store::check_revision(&db, expected)?;
        }
        let result = capture::save(&mut db, &request.capture, input)?;
        Ok(owned(serde_json::to_string(&result)?))
    })
}

/// # Safety
/// Close a handle returned from `unbuilt_open` exactly once, after all commands finish.
#[no_mangle]
pub unsafe extern "C" fn unbuilt_close(motor: *mut Motor) {
    if !motor.is_null() {
        drop(Box::from_raw(motor));
    }
}

/// # Safety
/// Free a string returned from this ABI exactly once.
#[no_mangle]
pub unsafe extern "C" fn unbuilt_free(value: *mut c_char) {
    if !value.is_null() {
        drop(CString::from_raw(value));
    }
}

#[cfg(test)]
mod tests;
