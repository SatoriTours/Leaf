package dev.leaf.testlists

import android.graphics.Insets
import android.graphics.Rect
import android.text.Selection
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.inputmethod.BaseInputConnection
import android.view.inputmethod.EditorInfo
import android.widget.Button
import android.widget.EditText
import android.widget.ScrollView
import android.widget.TextView
import dev.leaf.runtime.LeafDialogWindow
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
@Config(sdk=[34],qualifiers="mdpi",shadows=[ActionSink::class],
    instrumentedPackages=["dev.leaf.runtime"])
class RealFrameSheetTest {
    private lateinit var controller:ActivityController<BackTestActivity>
    private val leaf:LeafView get()=controller.get().leaf()
    private lateinit var fixtures:File

    @After fun clean() {
        if(::controller.isInitialized){leaf.disposeNative();controller.stop().destroy()}
    }

    private fun View.descendants():List<View> = listOf(this) + if(this is ViewGroup)
        (0 until childCount).flatMap{getChildAt(it).descendants()} else emptyList()
    private fun View.node(key:String):View? = descendants().singleOrNull{
        it.tag?.toString()?.endsWith("/k:${key.toByteArray().size}:$key")==true
    }
    private fun layout(v:View,w:Int,h:Int) {
        v.measure(View.MeasureSpec.makeMeasureSpec(w,View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(h,View.MeasureSpec.EXACTLY))
        v.layout(0,0,w,h)
    }
    private fun frame(name:String)=File(fixtures,"$name.lav").readBytes()
    private fun apply(vararg names:String) {
        for(name in names){leaf.stageNative(frame(name));leaf.applyNative()}
    }
    private fun start(abi:Int):Button {
        fixtures=File(checkNotNull(System.getenv("LEAF_SHEET_FRAMES")),abi.toString())
        controller=Robolectric.buildActivity(BackTestActivity::class.java)
            .create().start().postCreate(null).visible()
        controller.get().mountNow()
        leaf.bindNative(frame("directory"))
        leaf.editorsActiveNative(true)
        ActionSink.reset()
        for(name in File(fixtures,"directory-batches.txt").readLines())apply(name)
        layout(controller.get().window.decorView,440,640)
        val trigger=leaf.node("open-sheet") as Button
        assertTrue(trigger.requestFocus())
        assertTrue(trigger.performClick())
        return trigger
    }
    private fun open():LeafDialogWindow {
        apply("hold")
        leaf.stageNative(frame("open"))
        assertFalse(ShadowDialog.getLatestDialog()?.isShowing==true)
        assertNull(leaf.node("sheet-name"))
        leaf.applyNative()
        return showing()
    }
    private fun showing()=(ShadowDialog.getLatestDialog() as LeafDialogWindow).also {assertTrue(it.isShowing)}
    private fun viewport(dialog:LeafDialogWindow)=dialog.window!!.decorView.descendants().filterIsInstance<ScrollView>().single()
    private fun tap(dialog:LeafDialogWindow,target:View?=null) {
        val path=generateSequence(target){it.parent as? View}.toList()
        val x=if(target==null)1f else path.sumOf {it.left} - path.drop(1).sumOf {it.scrollX} + target.width/2f
        val y=if(target==null)1f else path.sumOf {it.top} - path.drop(1).sumOf {it.scrollY} + target.height/2f
        val down=MotionEvent.obtain(0L,0L,MotionEvent.ACTION_DOWN,x,y,0)
        val up=MotionEvent.obtain(0L,1L,MotionEvent.ACTION_UP,x,y,0)
        try {assertTrue(dialog.dispatchTouchEvent(down));dialog.dispatchTouchEvent(up)}
        finally {down.recycle();up.recycle()}
        shadowOf(android.os.Looper.getMainLooper()).idle()
    }

    @Test fun rightEdgeAndNativeInputSurviveImeAndBothFooterButtonsAreReachable() {
        val trigger=start(16)
        val dialog=open()
        val decor=dialog.window!!.decorView
        val viewport=viewport(dialog)
        val backdrop=viewport.parent as View
        layout(decor,440,640)
        assertEquals(360,viewport.width)
        assertEquals(440,viewport.right)
        assertEquals(0,viewport.top)
        assertEquals(640,viewport.height)
        val edit=decor.node("sheet-name") as EditText
        assertNull(leaf.node("sheet-name"))
        assertTrue(edit.requestFocus())
        val input=checkNotNull(edit.onCreateInputConnection(EditorInfo()))
        assertTrue(input.setSelection(0,edit.text.length))
        assertTrue(input.setComposingText("中文😀",1))
        assertEquals("中文😀",ActionSink.inputs.last().value)
        assertEquals(1,ActionSink.inputs.last().phase)
        apply("composing")
        assertTrue(BaseInputConnection.getComposingSpanStart(edit.text)>=0)
        assertTrue(input.commitText("中文😀草稿",1))
        assertEquals("中文😀草稿",ActionSink.inputs.last().value)
        assertEquals(4,ActionSink.inputs.last().phase)
        apply("edited")
        Selection.setSelection(edit.text,2,4)
        val route=checkNotNull(dialog.backRoute)
        route.begin()
        val shown=WindowInsets.Builder().setInsets(WindowInsets.Type.ime(),Insets.of(0,0,0,370))
            .setVisible(WindowInsets.Type.ime(),true).build()
        backdrop.dispatchApplyWindowInsets(shown)
        apply("refused","cancel-refused","narrow")
        layout(decor,256,500)
        route.commit(implicit=false)
        assertTrue(ActionSink.dismissals.isEmpty())
        assertSame(dialog,showing())
        assertSame(edit,decor.findFocus())
        assertEquals(2,edit.selectionStart)
        assertEquals(4,edit.selectionEnd)
        assertEquals("中文😀草稿",edit.text.toString())
        apply("failed-geometry") // model host rejected this native apply
        leaf.discardNative()
        leaf.geometryNative(frame("geometry-replay"))
        layout(decor,256,500)
        assertSame(edit,decor.findFocus())
        assertEquals(2,edit.selectionStart)
        assertEquals(4,edit.selectionEnd)
        val ticket=checkNotNull(leaf.editorFocus())
        assertEquals(2,ticket.start)
        assertEquals(4,ticket.end)
        assertEquals(256,viewport.width)
        assertEquals(130,viewport.height)
        assertTrue(viewport.canScrollVertically(1))
        val cancel=decor.node("sheet-cancel") as Button
        val apply=decor.node("sheet-apply") as Button
        assertTrue(viewport.requestChildRectangleOnScreen(viewport.getChildAt(0),
            Rect(0,viewport.getChildAt(0).height-24,viewport.width,viewport.getChildAt(0).height),true))
        assertTrue(viewport.scrollY>0)
        val clickCount=ActionSink.clicks.size
        tap(dialog,cancel)
        assertEquals(clickCount+1,ActionSink.clicks.size)
        assertTrue(dialog.isShowing)
        tap(dialog,apply)
        assertEquals(clickCount+2,ActionSink.clicks.size)
        assertNotEquals(ActionSink.clicks.takeLast(2)[0].handle,ActionSink.clicks.last().handle)
        // Restore focus only if the Activity's trigger is still visible.
        backdrop.dispatchApplyWindowInsets(WindowInsets.Builder().build())
        apply("wide","applied")
        layout(controller.get().window.decorView,440,640)
        assertFalse(dialog.isShowing)
        assertSame(trigger,leaf.findFocus())
        assertTrue(leaf.descendants().filterIsInstance<TextView>().any{it.text.toString().contains("已应用：中文😀草稿")})
    }

    @Test @Config(sdk=[28]) fun legacyResizedWindowKeepsSheetAtUsableRightEdge() {
        start(15)
        val dialog=open()
        val decor=dialog.window!!.decorView
        apply("composing","edited","refused","cancel-refused","narrow")
        layout(decor,256,130)
        val scroll=viewport(dialog)
        assertEquals(256,scroll.right)
        assertEquals(130,scroll.height)
        assertTrue(scroll.canScrollVertically(1))
        @Suppress("DEPRECATION") dialog.onBackPressed()
        assertEquals(listOf(4),ActionSink.dismissals.map {it.source})
        assertTrue(dialog.isShowing)
    }

    @Test fun scrimIsNotApplyAndStaleWindowCannotReachReplacement() {
        val trigger=start(15)
        val old=open()
        layout(old.window!!.decorView,440,640)
        val oldRoute=checkNotNull(old.backRoute)
        oldRoute.begin()
        val clicks=ActionSink.clicks.size
        tap(old)
        assertEquals(listOf(2),ActionSink.dismissals.map {it.source})
        assertEquals(clicks,ActionSink.clicks.size)
        assertTrue(old.isShowing)
        trigger.performClick()
        assertEquals(clicks,ActionSink.clicks.size)
        apply("composing","edited","refused","cancel-refused","narrow","wide","applied","release","reopened","discard-edit")
        val next=showing()
        assertNotSame(old,next)
        oldRoute.commit(implicit=false)
        assertTrue(ActionSink.backPhases.isEmpty())
        assertEquals(listOf(2),ActionSink.dismissals.map {it.source})
        assertTrue(next.isShowing)
        checkNotNull(next.backRoute).commit(implicit=true)
        assertEquals(listOf(2,4),ActionSink.dismissals.map {it.source})
        assertEquals(clicks,ActionSink.clicks.size)
        apply("dismissed","reopen-after-dismiss")
        val restored=showing()
        assertEquals("中文😀草稿",(restored.window!!.decorView.node("sheet-name") as EditText).text.toString())
        apply("cancelled")
        assertFalse(restored.isShowing)
    }
}
