package dev.leaf.testlists

import android.content.ClipboardManager
import android.content.Context
import android.os.Looper
import android.text.Spanned
import android.text.style.ForegroundColorSpan
import android.view.View
import android.view.ViewGroup
import android.view.inputmethod.BaseInputConnection
import android.view.inputmethod.EditorInfo
import android.widget.EditText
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
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk=[34],qualifiers="w360dp-h700dp-mdpi",shadows=[ActionSink::class],instrumentedPackages=["dev.leaf.runtime"])
class RealFrameP8EditorTest {
    private lateinit var controller:ActivityController<BackTestActivity>
    private lateinit var dir:File
    private val leaf:LeafView get()=controller.get().leaf()
    private val looper get()=shadowOf(Looper.getMainLooper())
    @After fun clean(){
        if(::controller.isInitialized){leaf.disposeNative();controller.stop().destroy()}
    }
    private fun View.all():List<View> = listOf(this)+if(this is ViewGroup)
        (0 until childCount).flatMap{getChildAt(it).all()} else emptyList()
    private fun node(key:String)=leaf.all().singleOrNull{
        it.tag?.toString()?.endsWith("/k:${key.toByteArray().size}:$key")==true
    }
    private fun widget(key:String)=checkNotNull(node(key))
    private fun shown(value:String)=leaf.all().filterIsInstance<TextView>().any{value in it.text}
    private fun frame(name:String)=File(dir,"$name.lav").readBytes()
    private fun apply(vararg names:String){
        for(name in names){
            leaf.stageNative(frame(name));leaf.applyNative()
            repeat(File(dir,"$name.count").readText().toInt()) {i->
                leaf.editNative(frame("$name-effect-$i"))
            }
        }
        val decor=controller.get().window.decorView
        decor.measure(View.MeasureSpec.makeMeasureSpec(360,View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(700,View.MeasureSpec.EXACTLY))
        decor.layout(0,0,360,700)
        looper.idle()
    }
    private fun start(){
        dir=File(checkNotNull(System.getenv("LEAF_P8_EDITOR_FRAMES")),"16")
        controller=Robolectric.buildActivity(BackTestActivity::class.java)
            .create().start().postCreate(null).visible()
        controller.get().mountNow()
        leaf.bindNative(frame("directory"))
        leaf.editorsActiveNative(true)
        ActionSink.reset()
        for(name in File(dir,"directory-batches.txt").readLines())apply(name)
    }
    private fun click(key:String){
        val n=ActionSink.checks.size
        val result=widget(key).performClick()
        looper.idle()
        assertTrue("no action $key",result || ActionSink.checks.size>n)
    }

    @Test fun nativeEditorAcceptsCompositionAndUndoAndProtectsReadOnlyAndFolds(){
        start()
        val editor=widget("document") as EditText
        assertEquals("逻辑行号",widget("line-numbers").contentDescription)
        val original=editor.text.toString()
        assertTrue(original.contains("\"name\": \"组件主题\""))
        assertTrue(editor.lineCount>4)
        val formatted=editor.text as Spanned
        assertTrue(formatted.getSpans(0,formatted.length,ForegroundColorSpan::class.java).isNotEmpty())
        assertTrue(editor.requestFocus())
        editor.setSelection(0,1)
        looper.idle()
        val selection=ActionSink.documentEdits.last()
        assertTrue(selection.only)
        assertEquals(0,selection.anchor);assertEquals(1,selection.caret)
        apply("selected")
        editor.setSelection(editor.length())
        val ime=checkNotNull(editor.onCreateInputConnection(EditorInfo()))
        assertTrue(ime.setComposingText("\n中",1))
        val composing=ActionSink.documentEdits.last()
        assertFalse(composing.only)
        assertEquals(1,composing.phase)
        assertTrue(BaseInputConnection.getComposingSpanStart(editor.text)>=0)
        apply("composing")
        assertTrue(BaseInputConnection.getComposingSpanStart(editor.text)>=0)
        assertTrue(ime.commitText("\n中文😀",1))
        assertEquals(4,ActionSink.documentEdits.last().phase)
        assertEquals(original+"\n中文😀",ActionSink.documentEdits.last().value)
        apply("committing","accepted")
        assertEquals(original+"\n中文😀",editor.text.toString())
        assertTrue(editor.onTextContextMenuItem(android.R.id.undo))
        assertEquals(original,editor.text.toString())
        assertEquals(original,ActionSink.documentEdits.last().value)
        apply("undo")
        click("p8-reject-edit")
        apply("hold")
        editor.setSelection(editor.length())
        assertTrue(ime.commitText("不接受",1))
        assertEquals(original+"不接受",ActionSink.documentEdits.last().value)
        apply("refused")
        assertEquals(original,editor.text.toString())
        assertTrue((editor.text as Spanned).getSpans(0,editor.length(),ForegroundColorSpan::class.java).isNotEmpty())
        click("p8-reject-edit")
        apply("release")
        click("p8-read-only")
        apply("read-only")
        assertNull(editor.onCreateInputConnection(EditorInfo()))
        assertTrue(editor.isTextSelectable)
        editor.setSelection(0,1)
        assertTrue(editor.onTextContextMenuItem(android.R.id.copy))
        val clipboard=controller.get().getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        assertEquals("{",clipboard.primaryClip?.getItemAt(0)?.text?.toString())
        assertFalse(ime.commitText("写入",1))
        assertEquals(original,editor.text.toString())
        click("p8-read-only")
        apply("writable","query")
        assertFalse(ime.commitText("过期",1))
        editor.setSelection(0)
        apply("home")
        click("p8-next-match")
        apply("found")
        assertEquals("radius",editor.text.subSequence(editor.selectionStart,editor.selectionEnd).toString())
        click("p8-fold")
        apply("folded")
        assertTrue(editor.text.contains("…"))
        assertFalse(editor.text.contains("radius"))
        assertTrue(editor.lineCount<original.lines().size)
        apply("fold-home")
        click("p8-next-match")
        apply("hidden-search")
        assertTrue(shown("无可见匹配"))
        click("p8-fold")
        apply("expanded")
        assertEquals(original,editor.text.toString())
        click("p8-fold")
        apply("folded-again")
        val folded=editor.text.toString()
        val marker=folded.indexOf('…')
        assertTrue(marker>=0)
        val foldedIme=checkNotNull(editor.onCreateInputConnection(EditorInfo()))
        editor.setSelection(marker+1)
        foldedIme.deleteSurroundingText(1,0)
        assertEquals(folded,editor.text.toString())
        editor.setSelection(0)
        assertTrue(foldedIme.commitText(" ",1))
        assertEquals(" "+original,ActionSink.documentEdits.last().value)
        apply("folded-edit")
        assertEquals(" "+original,editor.text.toString())
        click("p8-reset")
        apply("reset")
        assertEquals(original,editor.text.toString())
        assertEquals(0,editor.selectionStart)
        apply("left")
        assertFalse(editor.isAttachedToWindow)
    }
}
