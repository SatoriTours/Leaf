package dev.leaf.testlists

import android.graphics.Rect
import android.view.KeyEvent
import dev.leaf.runtime.LeafActivity
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.CompoundButton
import android.widget.TextView
import dev.leaf.runtime.LeafView
import java.io.File
import org.junit.After
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.android.controller.ActivityController
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowDialog

@RunWith(RobolectricTestRunner::class)
@Config(sdk=[34],qualifiers="mdpi",shadows=[ActionSink::class],instrumentedPackages=["dev.leaf.runtime"])
class RealFramePopoverTest {
    private lateinit var controller:ActivityController<BackTestActivity>
    private val leaf get()=controller.get().leaf()
    private lateinit var dir:File

    @After fun clean() {
        if(::controller.isInitialized){leaf.disposeNative();controller.stop().destroy()}
    }
    private fun View.all():List<View> = listOf(this) + if(this is ViewGroup)
        (0 until childCount).flatMap{getChildAt(it).all()} else emptyList()
    private fun node(id:String):View?=leaf.all().singleOrNull{
        it.tag?.toString()?.endsWith("/k:${id.toByteArray().size}:$id")==true
    }
    private fun frame(name:String)=File(dir,"$name.lav").readBytes()
    private fun layout(w:Int=360,h:Int=640) {
        val decor=controller.get().window.decorView
        decor.measure(View.MeasureSpec.makeMeasureSpec(w,View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(h,View.MeasureSpec.EXACTLY))
        decor.layout(0,0,w,h)
    }
    private fun apply(vararg names:String) {
        for(name in names){leaf.stageNative(frame(name));leaf.applyNative()}
        layout()
    }
    private fun start(abi:Int):Button {
        dir=File(checkNotNull(System.getenv("LEAF_POPOVER_FRAMES")),abi.toString())
        controller=Robolectric.buildActivity(BackTestActivity::class.java)
            .create().start().postCreate(null).visible()
        controller.get().mountNow()
        leaf.bindNative(frame("directory"))
        leaf.editorsActiveNative(true)
        ActionSink.reset()
        for(name in File(dir,"directory-batches.txt").readLines())apply(name)
        val trigger=node("view-options") as Button
        assertTrue(trigger.requestFocus())
        assertNull(node("grid-check"))
        return trigger
    }
    private fun tap(target:View?=null) {
        val path=generateSequence(target){if(it.parent===leaf)null else it.parent as? View}.toList()
        val x=if(target==null)350f else path.sumOf{it.left} - path.drop(1).sumOf{it.scrollX}+target.width/2f
        val y=if(target==null)550f else path.sumOf{it.top} - path.drop(1).sumOf{it.scrollY}+target.height/2f
        val down=MotionEvent.obtain(0,0,MotionEvent.ACTION_DOWN,x,y,0)
        val up=MotionEvent.obtain(0,1,MotionEvent.ACTION_UP,x,y,0)
        try {leaf.dispatchTouchEvent(down);leaf.dispatchTouchEvent(up)}
        finally {down.recycle();up.recycle()}
        shadowOf(android.os.Looper.getMainLooper()).idle()
    }
    private fun press(code:Int) {
        leaf.dispatchKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN,code))
        leaf.dispatchKeyEvent(KeyEvent(KeyEvent.ACTION_UP,code))
    }

    @Test fun nativePanelAnchorsWithoutModalAndOutsideDoesNotBlockBackground() {
        val trigger=start(15)
        apply("hold")
        val clickCount=ActionSink.clicks.size
        tap(trigger)
        assertEquals(listOf(0),ActionSink.popovers.map{it.cause})
        assertEquals(clickCount,ActionSink.clicks.size)
        leaf.stageNative(frame("opened"))
        assertNull(node("grid-check"))
        leaf.applyNative()
        layout()
        assertFalse(ShadowDialog.getLatestDialog()?.isShowing==true)
        assertNotEquals(View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS,leaf.importantForAccessibility)
        val grid=node("grid-check") as CompoundButton
        val panel=generateSequence(grid as View){it.parent as? View}
            .first{it is LeafView}
        assertNotSame(leaf,panel)
        val anchor=Rect(0,0,trigger.width,trigger.height)
        leaf.offsetDescendantRectToMyCoords(trigger,anchor)
        assertTrue(panel.top>=16 && panel.bottom<=624)
        assertEquals(250,panel.width)
        // Formal mobile fixture requests RIGHT + END. The shared planner
        // flips only if the opposite candidate fits the entire work area.
        val wantedTop=anchor.bottom-panel.height
        val right=anchor.right+4
        val left=anchor.left-4-panel.width
        val crossFits=wantedTop>=16 && wantedTop+panel.height<=624
        val chosen=if(crossFits && right+panel.width>344 && left>=16)left else right
        assertEquals(chosen.coerceIn(16,344-panel.width),panel.left)
        assertEquals(wantedTop.coerceIn(16,624-panel.height),panel.top)
        val background=node("p4-hold") as CompoundButton
        val count=ActionSink.checks.size
        tap(background)
        assertEquals(count+1,ActionSink.checks.size)
        assertEquals(listOf(0,2),ActionSink.popovers.map{it.cause})
        apply("refused")
        assertSame(grid,node("grid-check"))
        tap(grid)
        assertEquals(count+2,ActionSink.checks.size)
        apply("grid","narrow")
        layout(230,500)
        assertEquals(198,panel.width)
        assertEquals(16,panel.left)
        assertSame(grid,node("grid-check"))
        apply("wide","release")
        assertTrue(leaf.all().filterIsInstance<TextView>().any{it.text=="已开启辅助网格"})
    }

    @Test fun activityBackCannotFallThroughOrCloseAReplacementOrNewRevision() {
        start(16)
        val activity=controller.get()
        val owner=LeafActivity::class.java
        owner.getDeclaredField("resumed").apply {isAccessible=true}.setBoolean(activity,true)
        apply("hold","opened")
        fun generation()=owner.getDeclaredField("activeRegistration").apply {isAccessible=true}.getLong(activity)
        fun begin(gen:Long)=owner.getDeclaredMethod("beginBackGesture",Long::class.javaPrimitiveType)
            .apply{isAccessible=true}.invoke(activity,gen)
        fun commit(gen:Long)=owner.getDeclaredMethod("invokeBackGesture",
            Long::class.javaPrimitiveType,Boolean::class.javaPrimitiveType)
            .apply{isAccessible=true}.invoke(activity,gen,false)
        val first=generation()
        assertTrue(first>0)
        begin(first)
        apply("refused")
        commit(first)
        assertTrue(ActionSink.popovers.isEmpty() && ActionSink.backPhases.isEmpty())
        begin(first)
        commit(first)
        assertEquals(listOf(6),ActionSink.popovers.map{it.cause})
        begin(first)
        apply("grid","release","failed")
        leaf.replayNative(frame("replay"))
        leaf.bindNative(frame("rebind"))
        commit(first)
        assertEquals(listOf(6),ActionSink.popovers.map{it.cause})
        assertTrue(ActionSink.backPhases.isEmpty())
        assertNotNull(node("popover-done"))
    }

    @Test fun tabEscDoneAndRollbackUseAcceptedTargetsAndRestoreOnlyEligibleFocus() {
        val trigger=start(16)
        apply("hold","opened","refused","grid","release")
        val done=node("popover-done") as Button
        assertTrue(done.requestFocus())
        press(KeyEvent.KEYCODE_TAB)
        assertEquals(listOf(4),ActionSink.popovers.map{it.cause})
        assertSame(done,leaf.findFocus())
        press(KeyEvent.KEYCODE_ESCAPE)
        assertEquals(listOf(4,1),ActionSink.popovers.map{it.cause})
        val clicks=ActionSink.clicks.size
        assertTrue(done.performClick())
        assertEquals(clicks,ActionSink.clicks.size)
        assertEquals(3,ActionSink.popovers.last().cause)
        apply("failed")
        assertNull(node("popover-done"))
        leaf.discardNative()
        leaf.replayNative(frame("replay"))
        leaf.bindNative(frame("rebind"))
        layout()
        val replayed=node("popover-done")
        assertSame(replayed,leaf.findFocus())
        assertTrue((node("grid-check") as CompoundButton).isChecked)
        val hold=node("p4-hold")!!
        hold.isFocusableInTouchMode=true
        assertTrue(hold.requestFocus())
        apply("closed")
        assertSame(hold,leaf.findFocus())
        assertNull(node("popover-done"))
        apply("reopened")
        val newDone=node("popover-done")
        assertNotSame(replayed,newDone)
        val requestCount=ActionSink.popovers.size
        (replayed as Button).performClick()
        assertEquals(requestCount,ActionSink.popovers.size)
        apply("left")
        assertNull(node("popover-done"))
        assertFalse(trigger.isAttachedToWindow)
        assertTrue(ActionSink.backPhases.isEmpty())
    }
}
