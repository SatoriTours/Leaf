package dev.leaf.testlists

import android.app.Activity
import android.os.SystemClock
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.TextView
import dev.leaf.runtime.LeafRuntime
import dev.leaf.runtime.LeafView
import java.io.File
import org.junit.After
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.android.controller.ActivityController
import org.robolectric.annotation.Config

// Real Nim frame for the formal tooltip page. Only input dispatch and JNI fact
// recording are host-side; the tooltip is a native PopupWindow in this window.
@RunWith(RobolectricTestRunner::class)
@Config(sdk=[34],qualifiers="mdpi",shadows=[ActionSink::class],
    instrumentedPackages=["dev.leaf.runtime"])
class RealFrameTooltipTest {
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
    private fun scenario() {
        dir=File(root,"v16-tooltip")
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
    private fun button(key:String)=view.all().singleOrNull {
        it.tag?.toString()?.endsWith("/k:${key.toByteArray().size}:$key")==true
    } as? Button ?: error("missing button $key")
    private fun tipButton()=button("p4-tip")
    private fun tooltipShowing():Boolean =
        shadowOf(RuntimeEnvironment.getApplication()).latestPopupWindow?.isShowing==true
    private fun tooltipText():String =
        (shadowOf(RuntimeEnvironment.getApplication()).latestPopupWindow.contentView as TextView)
            .text.toString()
    private fun keys(v:View,code:Int):Boolean {
        val down=v.dispatchKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN,code))
        val up=v.dispatchKeyEvent(KeyEvent(KeyEvent.ACTION_UP,code))
        return down || up
    }
    private fun hover(v:View,action:Int) {
        val event=MotionEvent.obtain(SystemClock.uptimeMillis(),SystemClock.uptimeMillis(),
            action,2f,2f,0)
        try {
            // dispatchHoverEvent is protected; the production OnHoverListener is
            // still the real one exercised here.
            val method=View::class.java.getDeclaredMethod("dispatchHoverEvent",
                MotionEvent::class.java)
            method.isAccessible=true
            method.invoke(v,event)
        } finally {event.recycle()}
    }
    private fun assertNoBusinessFacts() {
        assertTrue(ActionSink.clicks.isEmpty())
        assertTrue(ActionSink.actions.isEmpty())
        assertTrue(ActionSink.menus.isEmpty())
        assertTrue(ActionSink.toasts.isEmpty())
    }

    @Test fun longPressAndKeyboardFocusShowRealNativeTooltip() {
        scenario()
        val tip=tipButton()
        assertTrue(view.all().filterIsInstance<TextView>().any {
            it.text.contains("悬停图标或用 Tab 聚焦")
        })
        assertFalse(tooltipShowing())
        val focusBefore=view.findFocus()
        assertTrue(tip.performLongClick())
        assertTrue(tooltipShowing())
        assertEquals("对比当前主题下的展示效果",tooltipText())
        keys(tip,KeyEvent.KEYCODE_ESCAPE)
        assertFalse(tooltipShowing())
        assertSame(focusBefore,view.findFocus())
        assertNoBusinessFacts()

        assertTrue(tip.requestFocus())
        assertTrue(tooltipShowing())
        assertEquals("对比当前主题下的展示效果",tooltipText())
        tip.clearFocus()
        assertFalse(tooltipShowing())
        assertNoBusinessFacts()
    }

    @Test fun escapeAndBackConsumeBeforeNavigationWithoutMovingFocus() {
        scenario()
        val tip=tipButton()
        assertTrue(tip.requestFocus())
        assertTrue(tooltipShowing())
        assertTrue(keys(tip,KeyEvent.KEYCODE_ESCAPE))
        assertFalse(tooltipShowing())
        assertTrue(tip.hasFocus())
        assertTrue(tip.performLongClick())
        assertTrue(tooltipShowing())
        assertTrue(keys(tip,KeyEvent.KEYCODE_BACK))
        assertFalse(tooltipShowing())
        assertTrue(tip.hasFocus())
        assertNoBusinessFacts()
    }

    @Test fun hoverShowsAndClosedHoverDoesNotImmediatelyReappear() {
        scenario()
        val tip=tipButton()
        hover(tip,MotionEvent.ACTION_HOVER_ENTER)
        assertTrue(tooltipShowing())
        keys(tip,KeyEvent.KEYCODE_ESCAPE)
        assertFalse(tooltipShowing())
        // Still hovering: no immediate re-show without a new enter.
        hover(tip,MotionEvent.ACTION_HOVER_ENTER)
        assertFalse(tooltipShowing())
        hover(tip,MotionEvent.ACTION_HOVER_EXIT)
        hover(tip,MotionEvent.ACTION_HOVER_ENTER)
        assertTrue(tooltipShowing())
        hover(tip,MotionEvent.ACTION_HOVER_EXIT)
        assertFalse(tooltipShowing())
        assertNoBusinessFacts()
    }

    @Test fun unbindingTheViewClosesTheTooltip() {
        scenario()
        val tip=tipButton()
        assertTrue(tip.requestFocus())
        assertTrue(tooltipShowing())
        (view.parent as ViewGroup).removeView(view)
        assertFalse(tooltipShowing())
        assertNoBusinessFacts()
    }

    @Test fun pauseAndPageLeaveCloseWithoutBusinessEvent() {
        scenario()
        val tip=tipButton()
        assertTrue(tip.requestFocus())
        assertTrue(tooltipShowing())
        view.pauseTooltip()
        assertFalse(tooltipShowing())
        assertTrue(tip.hasFocus())
        assertTrue(tip.performLongClick())
        assertTrue(tooltipShowing())
        apply("tooltip-leave")
        assertFalse(tooltipShowing())
        assertNoBusinessFacts()
    }
}
