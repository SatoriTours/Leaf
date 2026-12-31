#ifndef LEAF_ANDROID_VERSION_H
#define LEAF_ANDROID_VERSION_H
#include <jni.h>
/* Select the Views wire ABI from the loaded Kotlin host.
 * Priority: optional MAX_VISUAL_ABI (17/18) > MAX_ACTION_ABI (15/16) >
 * MAX_P2_ABI (11/12) > MAX_GALLERY_ABI (9/10) > MAX_VIEWS_ABI (<=8).
 * Missing-field probes clear only their own NoSuchFieldError and restore any
 * other pending exception, matching the historical bridge contract. */
static jint leaf_android_view_version(JNIEnv *env,jobject bridge) {
    jclass cls=(*env)->GetObjectClass(env,bridge);
    if(!cls)return 0;
    jclass missing=(*env)->FindClass(env,"java/lang/NoSuchFieldError");
    if(!missing)return 0;
    jfieldID visual=(*env)->GetStaticFieldID(env,cls,"MAX_VISUAL_ABI","I");
    if(visual) {
        jint max=(*env)->GetStaticIntField(env,cls,visual);
        return max<18 ? max : 18;
    }
    jthrowable no_visual=(*env)->ExceptionOccurred(env);
    if(!no_visual)return 0;
    (*env)->ExceptionClear(env);
    if(!(*env)->IsInstanceOf(env,no_visual,missing)) {
        (*env)->Throw(env,no_visual);return 0;
    }
    jfieldID actions=(*env)->GetStaticFieldID(env,cls,"MAX_ACTION_ABI","I");
    if(actions) {
        jint max=(*env)->GetStaticIntField(env,cls,actions);
        return max<16 ? max : 16;
    }
    jthrowable no_actions=(*env)->ExceptionOccurred(env);
    if(!no_actions)return 0;
    (*env)->ExceptionClear(env);
    if(!(*env)->IsInstanceOf(env,no_actions,missing)) {
        (*env)->Throw(env,no_actions);return 0;
    }
    jfieldID p2=(*env)->GetStaticFieldID(env,cls,"MAX_P2_ABI","I");
    if(p2) {
        jint max=(*env)->GetStaticIntField(env,cls,p2);
        return max<12 ? max : 12;
    }
    jthrowable no_p2=(*env)->ExceptionOccurred(env);
    if(!no_p2)return 0;
    (*env)->ExceptionClear(env);
    if(!(*env)->IsInstanceOf(env,no_p2,missing)) {
        (*env)->Throw(env,no_p2);return 0;
    }
    jfieldID gallery=(*env)->GetStaticFieldID(env,cls,"MAX_GALLERY_ABI","I");
    if(gallery) {
        jint max=(*env)->GetStaticIntField(env,cls,gallery);
        return max<10 ? max : 10;
    }
    jthrowable absent=(*env)->ExceptionOccurred(env);
    if(!absent)return 0;
    (*env)->ExceptionClear(env);
    if(!(*env)->IsInstanceOf(env,absent,missing)) {
        (*env)->Throw(env,absent);return 0;
    }
    jfieldID field=(*env)->GetStaticFieldID(env,cls,"MAX_VIEWS_ABI","I");
    if(!field) {
        jthrowable error=(*env)->ExceptionOccurred(env);
        if(!error)return 0;
        (*env)->ExceptionClear(env);
        if((*env)->IsInstanceOf(env,error,missing))return 6;
        (*env)->Throw(env,error);return 0;
    }
    jint max=(*env)->GetStaticIntField(env,cls,field);
    return max<8 ? max : 8;
}
#endif
