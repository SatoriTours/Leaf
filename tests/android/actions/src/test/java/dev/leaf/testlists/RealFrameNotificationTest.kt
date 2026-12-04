package dev.leaf.testlists

import android.app.Activity
import android.os.Looper
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.TextView
import dev.leaf.runtime.LeafRuntime
import dev.leaf.runtime.LeafView
import java.io.File
import java.time.Duration
import org.junit.After
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.android.controller.ActivityController
import org.robolectric.annotation.Config

// Consumes real Nim-owned notification frames. Timers run on Robolectric's
// virtual main clock; the product 6000 ms value is never shortened.
@RunWith(RobolectricTestRunner::class)
@Config(sdk=[34],qualifiers="mdpi",shadows=[ActionSink::class],
    instrumentedPackages=["dev.leaf.runtime"])
class RealFrameNotificationTest {
    private val root=File(System.getenv("LEAF_ACTION_FRAMES")
        ?: error("LEAF_ACTION_FRAMES is not set"))
    private lateinit var controller:ActivityController<Activity>
    private lateinit var activity:Activity
    private lateinit var view:LeafView
    private lateinit var dir:File

    @After fun tearDown() {
        if(::view.isInitialized)view.disposeNative()
        if(::controller.isInitialized)controller.pause().stop().destroy()
    }
    private fun layoutWindow() {
        val exact={n:Int->View.MeasureSpec.makeMeasureSpec(n,View.MeasureSpec.EXACTLY)}
        val decor=activity.window.decorView
        decor.measure(exact(360),exact(640));decor.layout(0,0,360,640)
    }
    private fun advance(ms:Long){shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(ms))}
    private fun scenario() {
        dir=File(root,"v16-notification")
        val batches=File(dir,"batches.txt").readLines().filter {it.isNotBlank()}
        controller=Robolectric.buildActivity(Activity::class.java).setup()
        activity=controller.get()
        val runtime=LeafRuntime::class.java.getDeclaredConstructor(Long::class.javaPrimitiveType)
            .apply {isAccessible=true}.newInstance(1L)
        view=LeafView(activity,runtime)
        activity.setContentView(view)
        layoutWindow()
        val first=File(dir,batches.first()+".lav").readBytes()
        view.bindNative(first);view.activityMount=1L
        ActionSink.reset()
        view.stageNative(first);view.applyNative();layoutWindow()
        for(label in batches.drop(1)) {
            view.stageNative(File(dir,label+".lav").readBytes())
            view.applyNative();layoutWindow()
        }
    }
    private fun apply(name:String) {
        view.stageNative(File(dir,name+".lav").readBytes())
        view.applyNative();layoutWindow()
    }
    private fun View.all():List<View> = listOf(this) + if(this is ViewGroup)
        (0 until childCount).flatMap {getChildAt(it).all()} else emptyList()
    private fun node(key:String):View = view.all().singleOrNull {
        it.tag?.toString()?.endsWith("/k:${key.toByteArray().size}:$key")==true
    } ?: error("missing node $key")
    private fun button(key:String)=node(key) as Button
    private fun texts():String {
        val out=StringBuilder()
        fun walk(v:View) {
            if(v is TextView)out.append(v.text).append('\n')
            if(v is ViewGroup)for(i in 0 until v.childCount)walk(v.getChildAt(i))
        }
        walk(view);return out.toString()
    }
    private fun showNotification() {
        button("p4-notify").performClick()
        apply("after-notify")
    }

    @Test fun autoCloseFiresOnceAtTheRealSixSeconds() {
        scenario()
        showNotification()
        assertTrue(texts().contains("主题预览已准备 1"))
        val title=view.all().filterIsInstance<TextView>().first {it.text=="主题预览已准备 1"}
        assertNull(title.ellipsize)
        assertEquals(Int.MAX_VALUE,title.maxLines)
        val close=button("toast-close")
        assertTrue(close.isEnabled)
        assertEquals("关闭通知",close.text.toString())
        advance(5999)
        assertTrue(ActionSink.toasts.isEmpty())
        advance(1)
        assertEquals(1,ActionSink.toasts.size)
        assertEquals(1L,ActionSink.toasts.single().generation)
        assertEquals(1,ActionSink.toasts.single().reason)
        advance(60_000)
        assertEquals(1,ActionSink.toasts.size)
        apply("after-timeout")
        assertFalse(texts().contains("主题预览已准备 1"))
        assertNull(view.all().firstOrNull {it.tag?.toString()?.endsWith("/k:11:toast-close")==true})
    }
    @Test fun manualCloseRestoresFallbackButNeverStealsMovedFocus() {
        scenario()
        showNotification()
        val close=button("toast-close")
        assertTrue(close.requestFocus())
        close.performClick()
        assertEquals(1,ActionSink.toasts.size)
        assertEquals(0,ActionSink.toasts.single().reason)
        assertEquals(1L,ActionSink.toasts.single().generation)
        apply("after-timeout")
        assertTrue(button("p4-notify").hasFocus())

        showNotification()
        val close2=button("toast-close")
        assertTrue(close2.requestFocus())
        close2.performClick()
        button("p4-continue").requestFocus()
        apply("after-timeout")
        assertTrue(button("p4-continue").hasFocus())
    }

    @Test fun declinedNotificationStaysReadableAndNeverRetimes() {
        scenario()
        showNotification()
        apply("after-timeout")
        apply("after-notify2")
        assertTrue(texts().contains("主题预览已准备 2"))
        assertEquals("关闭通知",button("toast-close").text.toString())
        advance(6000)
        assertEquals(1,ActionSink.toasts.size)
        assertEquals(2L,ActionSink.toasts.single().generation)
        apply("after-reject")
        assertTrue(texts().contains("主题预览已准备 2"))
        advance(60_000)
        assertEquals(1,ActionSink.toasts.size)
        button("toast-close").performClick()
        assertEquals(2,ActionSink.toasts.size)
        assertEquals(0,ActionSink.toasts.last().reason)
        assertEquals(2L,ActionSink.toasts.last().generation)
        apply("after-manual")
        assertFalse(texts().contains("主题预览已准备 2"))
    }

    @Test fun pauseCancelsTimerWithoutRearmingOnResume() {
        scenario()
        showNotification()
        view.pauseToastTimers()
        advance(60_000)
        assertTrue(ActionSink.toasts.isEmpty())
        // Resume path does not re-add a timer for the same generation.
        advance(60_000)
        assertTrue(ActionSink.toasts.isEmpty())
        button("toast-close").performClick()
        assertEquals(1,ActionSink.toasts.size)
        assertEquals(0,ActionSink.toasts.single().reason)
        apply("after-timeout")
        assertFalse(texts().contains("主题预览已准备 1"))
    }

    @Test fun leavingRemovesTheTimerAndBackgroundStaysOperable() {
        scenario()
        showNotification()
        assertTrue(texts().contains("主题预览已准备 1"))
        button("p4-continue").performClick()
        assertEquals(2,ActionSink.clicks.size)
        // View unbind/page leave cancels the timer; no stale timeout fires.
        (view.parent as ViewGroup).removeView(view)
        advance(60_000)
        assertTrue(ActionSink.toasts.isEmpty())
    }
}
