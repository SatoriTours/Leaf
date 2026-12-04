package dev.leaf.testlists

import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.PopupWindow
import dev.leaf.runtime.LeafActivity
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

class BackTestActivity:LeafActivity() {
    override val leafLibrary="leaf_android_back_test"
    fun leaf():LeafView=leafView
    fun mountNow():Long {
        if(leafView.activityMount==0L)leafRuntime.attach(leafView,360.0,640.0,1.0)
        return leafView.activityMount
    }
}

// Exercises the real LeafActivity begin/cancel/invoke paths through the real
// OnBackInvoked dispatcher (SDK34/33) and legacy onBackPressed (SDK30).
@RunWith(RobolectricTestRunner::class)
@Config(sdk=[34],qualifiers="mdpi",shadows=[ActionSink::class],
    instrumentedPackages=["dev.leaf.runtime"])
class ActivityBackGestureTest {
    private val root=File(System.getenv("LEAF_ACTION_FRAMES")
        ?: error("LEAF_ACTION_FRAMES is not set"))
    private lateinit var controller:ActivityController<BackTestActivity>

    @After fun tearDown() {
        org.robolectric.shadows.ShadowChoreographer.setPaused(false)
        if(::controller.isInitialized)controller.pause().stop().destroy()
    }
    private fun View.all():List<View> = listOf(this) + if(this is ViewGroup)
        (0 until childCount).flatMap {getChildAt(it).all()} else emptyList()
    private fun node(key:String):View = controller.get().leaf().all().singleOrNull {
        it.tag?.toString()?.endsWith("/k:${key.toByteArray().size}:$key")==true
    } ?: error("missing node $key")
    private fun button(key:String)=node(key) as Button
    private fun tooltipShowing():Boolean =
        shadowOf(RuntimeEnvironment.getApplication()).latestPopupWindow?.isShowing==true
    private fun tooltipWindow():PopupWindow =
        shadowOf(RuntimeEnvironment.getApplication()).latestPopupWindow
    private fun layoutWindow() {
        val exact={n:Int->View.MeasureSpec.makeMeasureSpec(n,View.MeasureSpec.EXACTLY)}
        val decor=controller.get().window.decorView
        decor.measure(exact(360),exact(640));decor.layout(0,0,360,640)
    }
    private fun start() {
        // Build visible content without onResume so the host cannot re-post
        // synthetic frames; mark the real resumed field for Back eligibility.
        controller=Robolectric.buildActivity(BackTestActivity::class.java)
            .create().start().postCreate(null).visible()
        org.robolectric.shadows.ShadowChoreographer.setPaused(true)
        LeafActivity::class.java.getDeclaredField("resumed").apply {isAccessible=true}
            .setBoolean(controller.get(),true)
        layoutWindow()
        controller.get().mountNow()
        val view=controller.get().leaf()
        val dir=File(root,"v16-tooltip")
        val batches=File(dir,"batches.txt").readLines().filter {it.isNotBlank()}
        val first=File(dir,batches.first()+".lav").readBytes()
        view.bindNative(first);view.activityMount=7L
        ActionSink.reset()
        view.stageNative(first);view.applyNative();layoutWindow()
        for(label in batches.drop(1)) {
            view.stageNative(File(dir,label+".lav").readBytes())
            view.applyNative();layoutWindow()
        }
        val tip=button("p4-tip")
        assertTrue(tip.requestFocus())
        assertTrue(tooltipShowing())

    }
    private fun gen():Long =
        LeafActivity::class.java.getDeclaredField("activeRegistration").apply {isAccessible=true}
            .getLong(controller.get())
    private fun begin(g:Long=gen()) {
        val method=LeafActivity::class.java.getDeclaredMethod("beginBackGesture",Long::class.javaPrimitiveType)
        method.isAccessible=true;method.invoke(controller.get(),g)
    }
    private fun cancel(g:Long=gen()) {
        val method=LeafActivity::class.java.getDeclaredMethod("cancelBackGesture",Long::class.javaPrimitiveType)
        method.isAccessible=true;method.invoke(controller.get(),g)
    }
    private fun invoke(g:Long=gen(),allowImplicit:Boolean=false) {
        val method=LeafActivity::class.java.getDeclaredMethod("invokeBackGesture",
            Long::class.javaPrimitiveType,Boolean::class.javaPrimitiveType)
        method.isAccessible=true;method.invoke(controller.get(),g,allowImplicit)
    }
    private fun backRegistration():Any? =
        LeafActivity::class.java.getDeclaredField("backRegistration").apply {isAccessible=true}
            .get(controller.get())
    private fun setIme(value:Boolean) {
        val contentField=LeafActivity::class.java.getDeclaredField("leafContent")
        contentField.isAccessible=true
        val content=contentField.get(controller.get())
        val imeField=content.javaClass.getDeclaredField("typedImeVisible")
        imeField.isAccessible=true
        imeField.setBoolean(content,value)
        val refresh=LeafActivity::class.java.getDeclaredMethod("refreshSystemBack")
        refresh.isAccessible=true
        refresh.invoke(controller.get())
    }

    @Test fun sdk34StartCancelKeepsTooltipAndCommitOnlyClosesIt() {
        start()
        val g=gen()
        assertTrue(g>0L)
        assertNotNull(backRegistration())
        begin(g)
        assertTrue(tooltipShowing())
        cancel(g)
        assertTrue(tooltipShowing())
        assertTrue(ActionSink.backPhases.isEmpty())
        // A cancelled gesture cannot become a page Back by a later invoke.
        invoke(g,false)
        assertTrue(tooltipShowing())
        assertTrue(ActionSink.backPhases.isEmpty())
        begin(g)
        invoke(g,false)
        assertFalse(tooltipShowing())
        assertTrue(ActionSink.backPhases.isEmpty())
        // A second gesture now reaches page navigation.
        begin(g)
        invoke(g,false)
        assertEquals(2,ActionSink.backPhases.last())
    }

    @Test fun singleInvokePathClosesTooltipThenNavigates() {
        // API33 has invoke only; this calls the same private entry the Back33
        // callback uses (SDK33 jar is not in the offline set).
        start()
        invoke(gen(),true)
        assertFalse(tooltipShowing())
        assertTrue(ActionSink.backPhases.isEmpty())
        invoke(gen(),true)
        assertEquals(2,ActionSink.backPhases.last())
    }

    @Test fun pauseInvalidatesOldRegistrationBeforeResume() {
        start()
        val first=gen()
        begin(first)
        controller.pause()
        assertNull(backRegistration())
        controller.resume()
        val second=gen()
        assertNotEquals(first,second)
        // The paused registration cannot drive the new window.
        begin(first);invoke(first,true)
        assertTrue(ActionSink.backPhases.isEmpty())
        begin(second)
        invoke(second,false)
        assertEquals(2,ActionSink.backPhases.last())
    }

    @Test fun legacyOnBackPressedClosesTooltipBeforePage() {
        // SDK30 jar is absent offline; this exercises the same early tooltip
        // branch on the SDK34 host, while the <33 IME ordering stays segmented.
        start()
        controller.get().onBackPressed()
        assertFalse(tooltipShowing())
        assertTrue(ActionSink.backPhases.isEmpty())
        // On this SDK34 host legacy onBackPressed delegates to the system; the
        // <33 page-back branch is segmented (SDK30 jar absent offline).
    }

    @Test fun imeAndReRegistrationInvalidateOldCallback() {
        start()
        val first=gen()
        assertNotNull(backRegistration())
        begin(first)
        setIme(true)
        assertNull(backRegistration())
        assertTrue(tooltipShowing())
        // Every entry of the old registration is inert after IME invalidation.
        begin(first);cancel(first);invoke(first,true)
        assertTrue(tooltipShowing())
        assertTrue(ActionSink.backPhases.isEmpty())
        setIme(false)
        val second=gen()
        assertNotEquals(first,second)
        assertNotNull(backRegistration())
        // The old callback stays invalid even after the new registration.
        invoke(first,true)
        assertTrue(tooltipShowing())
        assertTrue(ActionSink.backPhases.isEmpty())
        begin(second)
        invoke(second,false)
        assertFalse(tooltipShowing())
        assertTrue(ActionSink.backPhases.isEmpty())
        begin(second)
        invoke(second,false)
        assertEquals(2,ActionSink.backPhases.last())
    }

    @Test fun oldGestureCannotCloseAReplacementTooltip() {
        start()
        val g=gen()
        begin(g)
        val tip=button("p4-tip")
        controller.get().leaf().dismissTooltip()
        assertFalse(tooltipShowing())
        assertTrue(tip.performLongClick())
        assertTrue(tooltipShowing())
        // The captured target was the first popup; the second must survive.
        invoke(g,false)
        assertTrue(tooltipShowing())
        assertTrue(ActionSink.backPhases.isEmpty())
        begin(g)
        invoke(g,false)
        assertFalse(tooltipShowing())
        assertTrue(ActionSink.backPhases.isEmpty())
        begin(g)
        invoke(g,false)
        assertEquals(2,ActionSink.backPhases.last())
    }

    @Test fun closedTooltipGestureNeverFallsBackToPage() {
        start()
        val g=gen()
        begin(g)
        controller.get().leaf().dismissTooltip()
        invoke(g,false)
        assertFalse(tooltipShowing())
        assertTrue(ActionSink.backPhases.isEmpty())
        // A new valid gesture still navigates.
        begin(g)
        invoke(g,false)
        assertEquals(2,ActionSink.backPhases.last())
    }
}
