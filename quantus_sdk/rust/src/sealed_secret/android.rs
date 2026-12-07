//! The Android Keystore as the sealed store, through `SealedSecretStore.java`.

use super::{refusal, Failure, Refusal, SensitiveVec};
use jni_sys::{
    jbyteArray, jint, jobject, jvalue, JNIEnv, JavaVM, JNI_EDETACHED, JNI_OK, JNI_VERSION_1_6,
};
use std::ffi::{c_void, CStr, CString};
use std::ptr;
use std::sync::OnceLock;

const AVAILABLE: jint = 0;
const STORED: jint = 1;
const STORE: jint = 2;
const READ: jint = 3;
const DELETE: jint = 4;

/// `BiometricManager` statuses.
const BIOMETRIC_SUCCESS: i8 = 0;
const BIOMETRIC_ERROR_NONE_ENROLLED: i8 = 11;
const BIOMETRIC_ERROR_NO_HARDWARE: i8 = 12;
const BIOMETRIC_ERROR_UNSUPPORTED: i8 = -2;

const FAILURES: [Failure; 5] = [
    Failure::Cancelled,
    Failure::NotRecognised,
    Failure::Missing,
    Failure::Unavailable,
    Failure::Platform,
];

struct Attached {
    vm: *mut JavaVM,
    store: jobject,
}

unsafe impl Send for Attached {}
unsafe impl Sync for Attached {}

static ATTACHED: OnceLock<Attached> = OnceLock::new();

fn platform(detail: impl ToString) -> Refusal {
    refusal(Failure::Platform, detail)
}

#[no_mangle]
pub unsafe extern "system" fn Java_com_quantus_sealedsecret_SealedSecretStore_attach(
    env: *mut JNIEnv,
    store: jobject,
) {
    if ATTACHED.get().is_some() {
        return;
    }
    let jni = &**env;
    let mut vm = ptr::null_mut();
    if (jni.GetJavaVM.unwrap())(env, &mut vm) != JNI_OK {
        return;
    }
    let global = (jni.NewGlobalRef.unwrap())(env, store);
    if global.is_null() {
        (jni.ExceptionClear.unwrap())(env);
        return;
    }
    if ATTACHED.set(Attached { vm, store: global }).is_err() {
        (jni.DeleteGlobalRef.unwrap())(env, global);
    }
}

fn call(operation: jint, slot: &str, prompt: &str, secret: &[u8]) -> Result<SensitiveVec, Refusal> {
    let attached = ATTACHED
        .get()
        .ok_or_else(|| platform("SealedSecretStore was not bound to an activity"))?;
    let slot = CString::new(slot).map_err(platform)?;
    let prompt = CString::new(prompt).map_err(platform)?;
    let reply = unsafe {
        let vm = &**attached.vm;
        let mut env: *mut JNIEnv = ptr::null_mut();
        let slot_for_env = &mut env as *mut *mut JNIEnv as *mut *mut c_void;
        let joined_here =
            (vm.GetEnv.unwrap())(attached.vm, slot_for_env, JNI_VERSION_1_6) == JNI_EDETACHED;
        if joined_here
            && (vm.AttachCurrentThread.unwrap())(attached.vm, slot_for_env, ptr::null_mut())
                != JNI_OK
        {
            return Err(platform("This thread could not join the Java VM"));
        }
        let reply = exchange(env, attached.store, operation, &slot, &prompt, secret);
        if joined_here {
            (vm.DetachCurrentThread.unwrap())(attached.vm);
        }
        reply
    }?;
    match reply.first() {
        Some(0) => Ok(SensitiveVec(reply[1..].to_vec())),
        Some(&status) => Err(refusal(
            *FAILURES
                .get(status as usize - 1)
                .ok_or_else(|| platform(format!("Unknown status {status}")))?,
            String::from_utf8_lossy(&reply[1..]),
        )),
        None => Err(platform("SealedSecretStore answered nothing")),
    }
}

unsafe fn exchange(
    env: *mut JNIEnv,
    store: jobject,
    operation: jint,
    slot: &CStr,
    prompt: &CStr,
    secret: &[u8],
) -> Result<SensitiveVec, Refusal> {
    let secret_len = jint::try_from(secret.len())
        .map_err(|_| platform("Secret length exceeds JNI array limit"))?;
    let jni = &**env;
    let class = (jni.GetObjectClass.unwrap())(env, store);
    if class.is_null() {
        (jni.ExceptionClear.unwrap())(env);
        return Err(platform("SealedSecretStore class lookup failed"));
    }
    let method = (jni.GetMethodID.unwrap())(
        env,
        class,
        c"call".as_ptr(),
        c"(ILjava/lang/String;Ljava/lang/String;[B)[B".as_ptr(),
    );
    if method.is_null() {
        (jni.ExceptionClear.unwrap())(env);
        (jni.DeleteLocalRef.unwrap())(env, class);
        return Err(platform("SealedSecretStore.call is missing"));
    }
    let java_slot = (jni.NewStringUTF.unwrap())(env, slot.as_ptr());
    let java_prompt = (jni.NewStringUTF.unwrap())(env, prompt.as_ptr());
    let java_secret: jbyteArray = (jni.NewByteArray.unwrap())(env, secret_len);
    let mut java_reply: jbyteArray = ptr::null_mut();
    let reply = if java_slot.is_null()
        || java_prompt.is_null()
        || java_secret.is_null()
        || (jni.ExceptionCheck.unwrap())(env) != 0
    {
        (jni.ExceptionClear.unwrap())(env);
        Err(platform("JNI could not allocate call arguments"))
    } else {
        if secret_len > 0 {
            (jni.SetByteArrayRegion.unwrap())(
                env,
                java_secret,
                0,
                secret_len,
                secret.as_ptr().cast(),
            );
        }
        let arguments = [
            jvalue { i: operation },
            jvalue { l: java_slot },
            jvalue { l: java_prompt },
            jvalue { l: java_secret },
        ];
        java_reply = (jni.CallObjectMethodA.unwrap())(env, store, method, arguments.as_ptr());
        let threw = (jni.ExceptionCheck.unwrap())(env) != 0;
        if threw {
            (jni.ExceptionDescribe.unwrap())(env);
            (jni.ExceptionClear.unwrap())(env);
        }
        if threw || java_reply.is_null() {
            Err(platform("SealedSecretStore.call threw"))
        } else {
            let length = (jni.GetArrayLength.unwrap())(env, java_reply);
            let mut reply = SensitiveVec(vec![0u8; length as usize]);
            if length > 0 {
                (jni.GetByteArrayRegion.unwrap())(
                    env,
                    java_reply,
                    0,
                    length,
                    reply.0.as_mut_ptr().cast(),
                );
                blank(env, java_reply, length);
            }
            Ok(reply)
        }
    };
    if !java_secret.is_null() && secret_len > 0 {
        blank(env, java_secret, secret_len);
    }
    for local in [class, java_slot, java_prompt, java_secret, java_reply] {
        if !local.is_null() {
            (jni.DeleteLocalRef.unwrap())(env, local);
        }
    }
    reply
}

unsafe fn blank(env: *mut JNIEnv, array: jbyteArray, length: jint) {
    let zeros = vec![0i8; length as usize];
    ((**env).SetByteArrayRegion.unwrap())(env, array, 0, length, zeros.as_ptr());
}

pub(crate) fn available() -> Result<bool, Refusal> {
    match &call(AVAILABLE, "", "", &[])?[..] {
        [status] => match *status as i8 {
            BIOMETRIC_SUCCESS => Ok(true),
            BIOMETRIC_ERROR_NONE_ENROLLED
            | BIOMETRIC_ERROR_NO_HARDWARE
            | BIOMETRIC_ERROR_UNSUPPORTED => Ok(false),
            other => Err(refusal(
                Failure::Unavailable,
                format!("BiometricManager status {other}"),
            )),
        },
        _ => Err(platform("SealedSecretStore answered no status")),
    }
}

pub(crate) fn stored(slot: &str) -> Result<bool, Refusal> {
    match &call(STORED, slot, "", &[])?[..] {
        [0] => Ok(false),
        [1] => Ok(true),
        _ => Err(platform("SealedSecretStore answered no presence byte")),
    }
}

pub(crate) fn store(slot: &str, secret: &[u8]) -> Result<(), Refusal> {
    call(STORE, slot, "", secret).map(drop)
}

pub(crate) fn read(slot: &str, prompt: &str) -> Result<SensitiveVec, Refusal> {
    call(READ, slot, prompt, &[])
}

pub(crate) fn delete(slot: &str) -> Result<(), Refusal> {
    call(DELETE, slot, "", &[]).map(drop)
}
