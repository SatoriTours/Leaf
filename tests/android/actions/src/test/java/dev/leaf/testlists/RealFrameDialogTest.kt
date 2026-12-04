package dev.leaf.testlists

import android.app.Dialog
import android.graphics.Insets
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.WindowInsets
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import dev.leaf.runtime.LeafView
import dev.leaf.runtime.LeafDialogWindow
import java.io.File
import org.junit.After
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.android.controller.ActivityController
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowDialog

@RunWith(RobolectricTestRunner::class)
@Config(sdk=[34],qualifiers="mdpi",shadows=[ActionSink::class],
    instrumentedPackages=["dev.leaf.runtime"])
class RealFrameDialogTest {
    private lateinit var controller:ActivityController<BackTestActivity>
    private val leaf:LeafView get()=controller.get().leaf()

    private var running=false
    @After fun clean() {
        if(running){leaf.disposeNative();controller.stop().destroy();running=false}
    }
    private fun bytes(abi:Int,index:Int)=file(abi,"%03d.lav".format(index))
    private fun file(abi:Int,name:String)=File(File(checkNotNull(System.getenv("LEAF_DIALOG_FRAMES")),abi.toString()),name).readBytes()
    private fun View.children():List<View> = listOf(this) + if(this is ViewGroup)
        (0 until childCount).flatMap {getChildAt(it).children()} else emptyList()
    private fun View.node(key:String):View?=children().singleOrNull{
        it.tag?.toString()?.endsWith("/k:${key.toByteArray().size}:$key")==true
    }
    private fun layout(view:View) {
        view.measure(View.MeasureSpec.makeMeasureSpec(360,View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(640,View.MeasureSpec.EXACTLY))
        view.layout(0,0,360,640)
    }
    private fun apply(bytes:ByteArray){leaf.stageNative(bytes);leaf.applyNative()}
    private fun start(abi:Int):Button {
        controller=Robolectric.buildActivity(BackTestActivity::class.java)
            .create().start().postCreate(null).visible()
        running=true
        controller.get().mountNow()
        layout(controller.get().window.decorView)
        leaf.bindNative(bytes(abi,0))
        leaf.editorsActiveNative(true)
        ActionSink.reset()
        for(i in 0..3)apply(bytes(abi,i))
        layout(controller.get().window.decorView)
        val trigger=leaf.node("open-dialog") as Button
        assertTrue(trigger.requestFocus())
        assertTrue(trigger.performClick())
        assertNull(leaf.node("dialog-confirm"))
        return trigger
    }
    private fun showing():Dialog=checkNotNull(ShadowDialog.getLatestDialog()).also {assertTrue(it.isShowing)}

    @Test fun stagesBothPlanesWithoutShowingThenOpensIsolatedNativeWindow() {
        for(abi in listOf(15,16)){
            val trigger=start(abi)
            leaf.stageNative(bytes(abi,4))
            assertFalse(ShadowDialog.getLatestDialog()?.isShowing==true)
            assertTrue(trigger.isFocused)
            assertNull(leaf.node("dialog-confirm"))
            leaf.applyNative()
            val dialog=showing()
            val decor=checkNotNull(dialog.window).decorView
            layout(decor)
            assertNotSame(controller.get().window,dialog.window)
            assertNull(leaf.node("dialog-confirm"))
            val cancel=decor.node("dialog-cancel") as Button
            val confirm=decor.node("dialog-confirm") as Button
            assertTrue(cancel.isShown && confirm.isShown)
            assertTrue(decor.findFocus()!=null)
            assertEquals(View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS,leaf.importantForAccessibility)
            val oldClickCount=ActionSink.clicks.size
            trigger.performClick()
            assertEquals(oldClickCount,ActionSink.clicks.size)
            apply(bytes(abi,5))
            assertSame(dialog,showing())
            apply(bytes(abi,6))
            assertFalse(dialog.isShowing)
            assertTrue(trigger.isFocused)
            assertNotEquals(View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS,leaf.importantForAccessibility)
            clean()
        }
    }

    private fun key(dialog:Dialog,code:Int,phase:Int) = dialog.dispatchKeyEvent(KeyEvent(phase,code))
    private fun press(dialog:Dialog,code:Int) {
        key(dialog,code,KeyEvent.ACTION_DOWN);key(dialog,code,KeyEvent.ACTION_UP)
    }
    private fun tap(dialog:Dialog,x:Float,y:Float) {
        val down=MotionEvent.obtain(0L,0L,MotionEvent.ACTION_DOWN,x,y,0)
        val up=MotionEvent.obtain(0L,1L,MotionEvent.ACTION_UP,x,y,0)
        try {assertTrue(dialog.dispatchTouchEvent(down));dialog.dispatchTouchEvent(up)}
        finally {down.recycle();up.recycle()}
        org.robolectric.Shadows.shadowOf(android.os.Looper.getMainLooper()).idle()
    }
    private fun panel(dialog:Dialog)=dialog.window!!.decorView.node("p4-dialog") as ViewGroup
    private fun scrim(dialog:Dialog)=((panel(dialog).parent as View).parent as View).parent as View

    @Test fun sameWindowControlledDismissalsUseOneTypedTargetAndNoClick() {
        start(16)
        apply(bytes(16,4))
        val dialog=showing()
        val decor=dialog.window!!.decorView
        layout(decor)
        val body=panel(dialog)
        assertEquals(340,body.width)
        val viewport=(body.parent as View).parent as View
        assertTrue(kotlin.math.abs(2*viewport.left+viewport.width-scrim(dialog).width)<=1)
        assertTrue(kotlin.math.abs(2*viewport.top+viewport.height-scrim(dialog).height)<=1)
        val clickCount=ActionSink.clicks.size
        val x=decor.children().filterIsInstance<Button>().single {it.contentDescription=="关闭"}
        val ancestors=generateSequence(x as View){it.parent as? View}.toList()
        val xCenter=ancestors.sumOf{it.left-it.scrollX}+x.width/2f
        val yCenter=ancestors.sumOf{it.top-it.scrollY}+x.height/2f
        assertTrue(x.isShown && x.width>0 && x.height>0)
        tap(dialog,xCenter,yCenter)
        assertTrue(dialog.isShowing)
        assertEquals(listOf(1),ActionSink.dismissals.map{it.source})
        apply(bytes(16,5)) // refusal from the actual owner
        assertSame(dialog,showing())
        press(dialog,KeyEvent.KEYCODE_ESCAPE)
        @Suppress("DEPRECATION") dialog.onBackPressed()
        tap(dialog,1f,1f)
        assertEquals(listOf(1,0,4,2),ActionSink.dismissals.map{it.source})
        assertEquals(1,ActionSink.dismissals.map{it.handle}.distinct().size)
        assertEquals(clickCount,ActionSink.clicks.size)
        assertTrue(ActionSink.backPhases.isEmpty())
        (decor.node("dialog-cancel") as Button).performClick()
        assertEquals(clickCount+1,ActionSink.clicks.size)
        assertTrue(ActionSink.clicks.last().sequence>ActionSink.dismissals.last().sequence)
        assertTrue(dialog.isShowing)
    }

    @Test fun predictiveRouteCannotSurviveCancellationImeOrMountRebind() {
        start(16)
        apply(bytes(16,4))
        val dialog=showing() as LeafDialogWindow
        layout(dialog.window!!.decorView)
        val route=checkNotNull(dialog.backRoute)
        route.begin();route.cancel();route.commit(implicit=false)
        assertTrue(ActionSink.dismissals.isEmpty())
        route.begin()
        apply(bytes(16,5))
        route.commit(implicit=false) // the accepted revision changed
        assertTrue(ActionSink.dismissals.isEmpty())
        route.begin()
        val insets=WindowInsets.Builder().setInsets(WindowInsets.Type.ime(),Insets.of(0,0,0,200))
            .setVisible(WindowInsets.Type.ime(),true).build()
        val backdrop=scrim(dialog)
        backdrop.dispatchApplyWindowInsets(insets)
        assertNull(dialog.backRoute)
        route.commit(implicit=false)
        backdrop.dispatchApplyWindowInsets(WindowInsets.Builder().build())
        val newRoute=checkNotNull(dialog.backRoute)
        assertNotSame(route,newRoute)
        route.commit(implicit=true)
        assertTrue(ActionSink.dismissals.isEmpty())
        newRoute.begin()
        leaf.bindNative(file(16,"rebind.lav"))
        newRoute.commit(implicit=false)
        assertTrue(ActionSink.dismissals.isEmpty())
        checkNotNull(dialog.backRoute).commit(implicit=true)
        assertEquals(listOf(4),ActionSink.dismissals.map{it.source})
        assertTrue(ActionSink.backPhases.isEmpty())
        assertTrue(dialog.isShowing)
    }

    @Test @Config(sdk=[28]) fun legacyWindowBackIsControlledOnApi28() {
        start(15)
        apply(bytes(15,4))
        val dialog=showing()
        layout(dialog.window!!.decorView)
        @Suppress("DEPRECATION") dialog.onBackPressed()
        assertEquals(listOf(4),ActionSink.dismissals.map{it.source})
        assertTrue(ActionSink.backPhases.isEmpty())
        assertTrue(dialog.isShowing)
    }

    @Test fun staleKeyAndImeNeverFallThroughAndFailedCandidateReplaysFocus() {
        start(16)
        apply(bytes(16,4))
        val dialog=showing()
        val decor=dialog.window!!.decorView
        layout(decor)
        val cancel=decor.node("dialog-cancel") as Button
        assertTrue(cancel.requestFocus())
        val bad=bytes(16,4).clone()
        // In the envelope's private header, an invalid modal length must
        // reject before it touches either live plane.
        bad[8]=0
        assertThrows(IllegalStateException::class.java){leaf.stageNative(bad)}
        leaf.discardNative()
        assertSame(dialog,showing())
        assertSame(cancel,decor.findFocus())
        apply(bytes(16,5))
        val scrim=scrim(dialog)
        val ime=WindowInsets.Builder().setInsets(WindowInsets.Type.ime(),Insets.of(0,0,0,200))
            .setVisible(WindowInsets.Type.ime(),true).build()
        key(dialog,KeyEvent.KEYCODE_ESCAPE,KeyEvent.ACTION_DOWN)
        scrim.dispatchApplyWindowInsets(ime)
        key(dialog,KeyEvent.KEYCODE_ESCAPE,KeyEvent.ACTION_UP)
        @Suppress("DEPRECATION") dialog.onBackPressed()
        assertTrue(ActionSink.dismissals.isEmpty())
        scrim.dispatchApplyWindowInsets(WindowInsets.Builder().build())
        key(dialog,KeyEvent.KEYCODE_ESCAPE,KeyEvent.ACTION_DOWN)
        leaf.stageNative(file(16,"failed.lav"))
        leaf.applyNative() // simulate failure after native mutation, then owner replay
        assertFalse(dialog.isShowing)
        leaf.discardNative()
        leaf.replayNative(file(16,"replay.lav"))
        leaf.bindNative(file(16,"rebind.lav"))
        val restored=showing()
        assertNotSame(dialog,restored)
        val restoredDecor=restored.window!!.decorView
        layout(restoredDecor)
        assertSame(restoredDecor.node("dialog-cancel"),restoredDecor.findFocus())
        assertNotNull(leaf.children().filterIsInstance<android.widget.TextView>().find {it.text=="未执行归档"})
        key(dialog,KeyEvent.KEYCODE_ESCAPE,KeyEvent.ACTION_UP)
        key(restored,KeyEvent.KEYCODE_ESCAPE,KeyEvent.ACTION_UP)
        assertTrue(ActionSink.dismissals.isEmpty())
        assertTrue(ActionSink.backPhases.isEmpty())
        press(restored,KeyEvent.KEYCODE_ESCAPE)
        assertEquals(listOf(0),ActionSink.dismissals.map{it.source})
        apply(bytes(16,6))
        assertFalse(restored.isShowing)
        assertSame(leaf.node("open-dialog"),leaf.findFocus())
    }
}
