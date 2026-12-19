//! JNI bridge to the Android Keystore-backed SecretStore and widget refresh helper.

pub fn secret_call(method: &str, key: &str, value: Option<&str>) -> Result<Option<String>, String> {
    use jni::objects::{JObject, JString, JValue};
    use jni::JavaVM;

    let ctx = ndk_context::android_context();
    let vm = unsafe { JavaVM::from_raw(ctx.vm() as *mut jni::sys::JavaVM) }.map_err(|e| e.to_string())?;
    let mut env = vm.attach_current_thread().map_err(|e| e.to_string())?;
    let context = unsafe { JObject::from_raw(ctx.context() as jni::sys::jobject) };
    let class = env
        .find_class("com/christian/agentpace/SecretStore")
        .map_err(|e| e.to_string())?;
    let key_obj: JObject = env.new_string(key).map_err(|e| e.to_string())?.into();

    match method {
        "get" => {
            let res = env
                .call_static_method(
                    &class,
                    "get",
                    "(Landroid/content/Context;Ljava/lang/String;)Ljava/lang/String;",
                    &[JValue::Object(&context), JValue::Object(&key_obj)],
                )
                .map_err(|e| e.to_string())?;
            let obj = res.l().map_err(|e| e.to_string())?;
            if obj.is_null() {
                return Ok(None);
            }
            let s: String = env
                .get_string(&JString::from(obj))
                .map_err(|e| e.to_string())?
                .into();
            Ok(Some(s))
        }
        "set" => {
            let val_obj: JObject = env
                .new_string(value.unwrap_or(""))
                .map_err(|e| e.to_string())?
                .into();
            env.call_static_method(
                &class,
                "set",
                "(Landroid/content/Context;Ljava/lang/String;Ljava/lang/String;)V",
                &[
                    JValue::Object(&context),
                    JValue::Object(&key_obj),
                    JValue::Object(&val_obj),
                ],
            )
            .map_err(|e| e.to_string())?;
            Ok(None)
        }
        "delete" => {
            env.call_static_method(
                &class,
                "delete",
                "(Landroid/content/Context;Ljava/lang/String;)V",
                &[JValue::Object(&context), JValue::Object(&key_obj)],
            )
            .map_err(|e| e.to_string())?;
            Ok(None)
        }
        _ => Ok(None),
    }
}

pub fn refresh_widgets() -> Result<(), String> {
    use jni::objects::{JObject, JValue};
    use jni::JavaVM;

    let ctx = ndk_context::android_context();
    let vm = unsafe { JavaVM::from_raw(ctx.vm() as *mut jni::sys::JavaVM) }.map_err(|e| e.to_string())?;
    let mut env = vm.attach_current_thread().map_err(|e| e.to_string())?;
    let context = unsafe { JObject::from_raw(ctx.context() as jni::sys::jobject) };
    let class = env
        .find_class("com/christian/agentpace/AgentPaceWidgetProvider")
        .map_err(|e| e.to_string())?;
    env.call_static_method(
        &class,
        "refreshAllFromRust",
        "(Landroid/content/Context;)V",
        &[JValue::Object(&context)],
    )
    .map_err(|e| e.to_string())?;
    Ok(())
}

