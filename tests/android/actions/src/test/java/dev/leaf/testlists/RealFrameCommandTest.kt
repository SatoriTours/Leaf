package dev.leaf.testlists

import android.graphics.Rect
import android.graphics.drawable.ColorDrawable
import dev.leaf.runtime.LeafActivity
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.inputmethod.BaseInputConnection
import android.view.inputmethod.EditorInfo
import android.widget.Button
import android.widget.EditText
import android.widget.ScrollView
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

@RunWith(RobolectricTestRunner::class)
@Config(sdk=[34],qualifiers="mdpi",shadows=[ActionSink::class],instrumentedPackages=["dev.leaf.runtime"])
class RealFrameCommandTest {
    private lateinit var controller:ActivityController<BackTestActivity>
    private val leaf:LeafView get()=controller.get().leaf()
    private lateinit var dir:File

    @After fun clean() {
        if(::controller.isInitialized){leaf.disposeNative();controller.stop().destroy()}
    }
    private fun View.all():List<View> = listOf(this) + if(this is ViewGroup)
        (0 until childCount).flatMap{getChildAt(it).all()} else emptyList()
    private fun node(id:String):View?=leaf.all().singleOrNull{
        it.tag?.toString()?.endsWith("/k:${id.toByteArray().size}:$id")==true
    }
    private fun text(s:String)=leaf.all().filterIsInstance<TextView>().any {it.text.toString().contains(s)}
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
    private fun start(abi:Int):EditText {
        dir=File(checkNotNull(System.getenv("LEAF_COMMAND_FRAMES")),abi.toString())
        controller=Robolectric.buildActivity(BackTestActivity::class.java)
            .create().start().postCreate(null).visible()
        controller.get().mountNow()
        leaf.bindNative(frame("directory"))
        leaf.editorsActiveNative(true)
        ActionSink.reset()
        for(name in File(dir,"directory-batches.txt").readLines())apply(name)
        return (node("command-query") as EditText).also {assertTrue(it.requestFocus())}
    }
    private fun enterKey(view:EditText,action:Int,repeat:Int=0) =
        view.dispatchKeyEvent(KeyEvent(1L,if(action==KeyEvent.ACTION_DOWN)1L else 2L,
            action,KeyEvent.KEYCODE_ENTER,repeat))

    private fun tap(target:View) {
        val rect=Rect(0,0,target.width,target.height)
        leaf.offsetDescendantRectToMyCoords(target,rect)
        val x=rect.exactCenterX()
        val y=rect.exactCenterY()
        val down=MotionEvent.obtain(0,0,MotionEvent.ACTION_DOWN,x,y,0)
        val up=MotionEvent.obtain(0,1,MotionEvent.ACTION_UP,x,y,0)
        try {assertTrue(leaf.dispatchTouchEvent(down));leaf.dispatchTouchEvent(up)}
        finally {down.recycle();up.recycle()}
        shadowOf(android.os.Looper.getMainLooper()).idle()
    }

    @Test fun nativeQueryCompositionAndSinglePhysicalEnterKeepFocusAndTheme() {
        val query=start(16)
        val initialCanvas=(leaf.background as ColorDrawable).color
        val info=EditorInfo()
        val input=checkNotNull(query.onCreateInputConnection(info))
        assertEquals(EditorInfo.IME_ACTION_SEARCH,info.imeOptions and EditorInfo.IME_MASK_ACTION)
        assertTrue(input.setComposingText("深",1))
        assertEquals("深",ActionSink.inputs.last().value)
        assertEquals(1,ActionSink.inputs.last().phase)
        assertTrue(BaseInputConnection.getComposingSpanStart(query.text)>=0)
        assertTrue(input.performEditorAction(EditorInfo.IME_ACTION_SEARCH))
        enterKey(query,KeyEvent.ACTION_DOWN)
        assertTrue(input.commitText("深色",1))
        enterKey(query,KeyEvent.ACTION_UP)
        assertTrue(ActionSink.commands.isEmpty())
        apply("dark-results")
        assertSame(query,leaf.findFocus())
        assertEquals("深色",query.text.toString())
        assertEquals(2,query.selectionEnd)
        assertNull(node("command-light"))
        assertNotNull(node("command-dark"))
        enterKey(query,KeyEvent.ACTION_DOWN)
        enterKey(query,KeyEvent.ACTION_DOWN,1)
        enterKey(query,KeyEvent.ACTION_UP)
        enterKey(query,KeyEvent.ACTION_UP)
        assertEquals(1,ActionSink.commands.size)
        apply("dark-applied")
        assertTrue(text("最近命令：dark"))
        assertNotEquals(initialCanvas,(leaf.background as ColorDrawable).color)
        assertSame(query,leaf.findFocus())
        assertTrue(input.performEditorAction(EditorInfo.IME_ACTION_SEARCH))
        assertEquals(2,ActionSink.commands.size)
    }

    @Test @Config(sdk=[28]) fun legacySystemBackRoutesToDirectoryNotCommand() {
        val query=start(15)
        apply("dark-results","dark-applied","no-match","only-disabled","records","added",
            "all-results","compact","restored","cleared")
        val host=controller.get()
        val resumed=LeafActivity::class.java.getDeclaredField("resumed").apply{isAccessible=true}
        resumed.setBoolean(host,true)
        @Suppress("DEPRECATION") host.onBackPressed()
        assertEquals(listOf(0,2),ActionSink.backPhases)
        assertTrue(ActionSink.commands.isEmpty())
        apply("left")
        assertNotNull(node("entry-command"))
        assertFalse(query.isAttachedToWindow)
        assertNull(node("command-viewport"))
    }

    @Test fun nativeVerticalResultScrollKeepsAllChoicesReachableAndRejectsDetachedControls() {
        val query=start(15)
        val viewport=node("command-viewport") as ScrollView
        assertEquals(112,viewport.height)
        assertEquals(1,viewport.childCount)
        assertTrue(viewport.canScrollVertically(1))
        assertTrue(text("主题") && text("检查记录"))
        val disabled=node("command-clear") as Button
        assertFalse(disabled.isEnabled)
        val oldClicks=ActionSink.clicks.size
        disabled.performClick()
        assertEquals(oldClicks,ActionSink.clicks.size)
        apply("dark-results","dark-applied","no-match")
        assertTrue(text("没有匹配命令"))
        assertFalse(viewport.canScrollVertically(1))
        apply("only-disabled")
        assertFalse((node("command-clear") as Button).isEnabled)
        apply("records","added","all-results","compact")
        layout(320,300)
        assertSame(query,leaf.findFocus())
        assertSame(viewport,node("command-viewport"))
        assertTrue(viewport.height in 1..112)
        apply("restored")
        val body=viewport.getChildAt(0)
        val clear=node("command-clear") as Button
        assertTrue(clear.isEnabled)
        assertTrue(viewport.requestChildRectangleOnScreen(body,
            Rect(0,body.height-32,body.width,body.height),true))
        assertTrue(viewport.scrollY>0)
        tap(clear)
        assertEquals(oldClicks+1,ActionSink.clicks.size)
        assertEquals(ActionSink.clicks.last().revision,ActionSink.clicks.last().binding)
        apply("cleared")
        assertTrue(text("检查记录 0 条"))
        val saved=checkNotNull(query.onCreateInputConnection(EditorInfo()))
        apply("left")
        assertNull(node("command-viewport"))
        assertFalse(query.isAttachedToWindow)
        clear.performClick()
        saved.performEditorAction(EditorInfo.IME_ACTION_SEARCH)
        assertEquals(oldClicks+1,ActionSink.clicks.size)
        assertTrue(ActionSink.commands.isEmpty())
    }
}
