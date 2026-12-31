# Offline Android host tests

Use one Gradle project for the actions and lists JVM tests. The separate
`tests/android/lists/build.gradle` remains the native/device fixture project;
do not use it for Robolectric.

From the repository root, with Nim 2.2.6, JDK 21, Gradle 9.1.0 and already
cached dependencies, SDK API 36 / build-tools 36.0.0:

```sh
NIM=/path/to/nim GRADLE=/path/to/gradle \
JAVA_HOME=/path/to/jdk-21 ANDROID_HOME=/path/to/Android/Sdk \
GRADLE_RO_DEP_CACHE=/path/to/cached-gradle-home/caches \
LEAF_ROBOLECTRIC_JARS=/path/to/cached-robolectric-jars \
bash tests/android/run-host-tests.sh all /tmp/leaf-host-tests-new
```

Choose `actions` or `lists` instead of `all` for a smaller run. The output
directory must not exist; it owns the frame files, Nim and Gradle caches, logs
and JUnit XML (`gradle-build/test-results/testDebugUnitTest/`). The Robolectric
directory contains the pre-cached instrumented Android JARs (API 28, 29, 34
and 35). There is no download or fallback; missing tools or fixture output fail
the run. If a command fails, check the relevant file in `logs/`.

The script generates LAV payloads from this checkout's actual owner turns.
`fixture-map.tsv` records each producer and environment variable; additionally
both list focus cases share the Tree/VirtualList producer. Gallery (ABI 9–12),
Notes IME and Multiline write their separate names to the lists frame directory;
ResizeActivity and RefreshActivity exercise Activity with a JNI substitute and
need no frame producer of their own. RefreshActivity covers demand-driven
Choreographer scheduling: idle frames stop, accepted facts coalesce, pending
work follows the frame cadence, and pause/resume, rejected turns, native errors
and destruction cannot leave or replay stale callbacks. The few focused
ActionMenu/Popup contract tests still use their own inline inputs. JVM results
do not cover APK installation, live JNI, system IME, Back delivery on a device,
or accessibility service behavior.

The native scheduler hint leaf_android_pending has separate Nim host tests for
queued events, retained task completion, animation demand/completion, list
settling and pause/stale-mount idle reporting. They live in tests/nim so the
default scripts/test.nim run discovers them:

    nim c -r --skipUserCfg:on --hints:off --threads:on --mm:orc --path:src tests/nim/test_android_pending.nim
    nim c -r --skipUserCfg:on --hints:off --threads:on --mm:orc --path:src tests/nim/test_android_pending_animation.nim
    nim c -r --skipUserCfg:on --hints:off --threads:on --mm:orc --path:src tests/nim/test_android_pending_list.nim
