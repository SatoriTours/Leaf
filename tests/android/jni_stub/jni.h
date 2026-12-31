#ifndef LEAF_TEST_JNI_STUB_H
#define LEAF_TEST_JNI_STUB_H
#include <stdint.h>
typedef int32_t jint;
typedef uint8_t jboolean;
typedef void *jobject;
typedef void *jclass;
typedef void *jfieldID;
typedef void *jthrowable;
typedef void *jmethodID;
typedef void *jbyteArray;
typedef void *jdoubleArray;
struct JNINativeInterface;
typedef const struct JNINativeInterface *JNIEnv;
typedef struct JNINativeInterface {
    jclass (*GetObjectClass)(JNIEnv *, jobject);
    jclass (*FindClass)(JNIEnv *, const char *);
    jfieldID (*GetStaticFieldID)(JNIEnv *, jclass, const char *, const char *);
    jint (*GetStaticIntField)(JNIEnv *, jclass, jfieldID);
    jthrowable (*ExceptionOccurred)(JNIEnv *);
    void (*ExceptionClear)(JNIEnv *);
    jboolean (*IsInstanceOf)(JNIEnv *, jobject, jclass);
    jint (*Throw)(JNIEnv *, jthrowable);
} JNINativeInterface;
#define JNI_TRUE ((jboolean)1)
#define JNI_FALSE ((jboolean)0)
#endif
