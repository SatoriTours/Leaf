package dev.leaf.testlists

import android.content.ClipboardManager
import android.content.Context
import android.os.Looper
import android.os.SystemClock
import android.text.Selection
import android.text.Spannable
import android.text.Spanned
import android.text.style.BackgroundColorSpan
import android.text.style.ClickableSpan
import android.text.style.StyleSpan
import android.text.style.URLSpan
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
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
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk=[34],qualifiers="w360dp-h700dp-mdpi",shadows=[ActionSink::class],instrumentedPackages=["dev.leaf.runtime"])
class RealFrameP8ReaderTest {
    private lateinit var controller:ActivityController<BackTestActivity>
    private lateinit var dir:File
    private val leaf:LeafView get()=controller.get().leaf()
    @After fun clean(){
        if(::controller.isInitialized){leaf.disposeNative();controller.stop().destroy()}
    }
    private fun View.all():List<View> = listOf(this)+if(this is ViewGroup)
        (0 until childCount).flatMap{getChildAt(it).all()} else emptyList()
    private fun document()=leaf.all().single{it.tag?.toString()?.endsWith("/k:8:document")==true} as ScrollView
    private fun reader()=document().getChildAt(0) as TextView
    private fun shown(text:String)=leaf.all().filterIsInstance<TextView>().any{text in it.text}
    private fun frame(name:String)=File(dir,"$name.lav").readBytes()
    private fun apply(name:String,width:Int=360){
        leaf.stageNative(frame(name));leaf.applyNative()
        val decor=controller.get().window.decorView
        decor.measure(View.MeasureSpec.makeMeasureSpec(width,View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(700,View.MeasureSpec.EXACTLY))
        decor.layout(0,0,width,700)
        shadowOf(Looper.getMainLooper()).idle()
    }
    private fun start(abi:Int,demo:String){
        dir=File(checkNotNull(System.getenv("LEAF_P8_READER_FRAMES")),"$abi-$demo")
        controller=Robolectric.buildActivity(BackTestActivity::class.java)
            .create().start().postCreate(null).visible()
        controller.get().mountNow()
        leaf.bindNative(frame("directory"))
        leaf.editorsActiveNative(true)
        ActionSink.reset()
        for(name in File(dir,"directory-batches.txt").readLines())apply(name)
    }

    private fun copy(text:TextView,needle:String){
        assertTrue(text.isTextSelectable)
        assertTrue(text.requestFocus())
        val at=text.text.toString().indexOf(needle)
        assertTrue(at>=0)
        Selection.setSelection(text.text as Spannable,at,at+needle.length)
        assertTrue(text.onTextContextMenuItem(android.R.id.copy))
        val clipboard=controller.get().getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        assertEquals(needle,clipboard.primaryClip?.getItemAt(0)?.text?.toString())
    }

    @Test fun markdownWrapsCopiesAndEmitsOnlyTypedSafeLink(){
        start(15,"text-view")
        val text=reader()
        assertTrue(text.text.contains("<script>这一行只是文本。</script>"))
        assertFalse(text.text.contains("**语义加粗**"))
        val wideLines=text.lineCount
        apply("narrow",216)
        assertSame(text,reader())
        assertTrue(text.lineCount>wideLines)
        apply("wide")
        assertEquals(wideLines,text.lineCount)
        val spans=text.text as Spanned
        assertTrue(spans.getSpans(0,spans.length,StyleSpan::class.java).isNotEmpty())
        assertTrue(spans.getSpans(0,spans.length,URLSpan::class.java).isEmpty())
        copy(text,"语义加粗")
        assertTrue(document().canScrollVertically(1))
        val link=spans.getSpans(0,spans.length,ClickableSpan::class.java).single()
        val at=spans.getSpanStart(link)
        val stop=spans.getSpanEnd(link)
        val line=text.layout.getLineForOffset(at)
        // Use the actual glyph coordinates through the native viewport.
        val y=((text.layout.getLineTop(line)+text.layout.getLineBottom(line))/2)
        document().scrollTo(0,(y-70).coerceAtLeast(0))
        val now=SystemClock.uptimeMillis()
        val x=(text.layout.getPrimaryHorizontal(at)+text.layout.getPrimaryHorizontal(at+1))/2
        for(action in listOf(MotionEvent.ACTION_DOWN,MotionEvent.ACTION_UP)){
            val e=MotionEvent.obtain(now,now+15,action,x,y.toFloat()-document().scrollY,0)
            try{document().dispatchTouchEvent(e)}finally{e.recycle()}
        }
        val fact=ActionSink.documentLinks.single()
        assertEquals(at,fact.first);assertEquals(stop,fact.last)
        assertEquals(fact.revision,fact.binding)
        assertNull(shadowOf(controller.get()).nextStartedActivity)
        apply("linked")
        assertTrue(shown("收到链接请求：https://example.org/docs"))
        apply("raw")
        assertSame(text,reader())
        assertTrue(text.text.contains("**语义加粗**"))
        assertTrue(text.text.contains("[查看项目说明](https://example.org/docs)"))
        link.onClick(text)
        assertEquals(1,ActionSink.documentLinks.size)
        apply("markdown")
        val active=(text.text as Spanned).getSpans(0,text.text.length,ClickableSpan::class.java).single()
        apply("left")
        active.onClick(text)
        assertEquals(1,ActionSink.documentLinks.size)
    }

    @Test fun diffKeepsNativeMultilineCopyAndRealFormatsThenUnchanged(){
        start(16,"diff")
        val diff=reader()
        assertTrue(diff.text.contains("上下文 |"))
        assertTrue(diff.text.contains("删除 |"))
        assertTrue(diff.text.contains("新增 |"))
        val spans=diff.text as Spanned
        assertTrue(spans.getSpans(0,spans.length,BackgroundColorSpan::class.java).isNotEmpty())
        copy(diff,"原生画廊使用可复制")
        apply("unchanged")
        assertSame(diff,reader())
        assertTrue(diff.text.contains("上下文 |"))
        assertFalse(diff.text.contains("新增 |"))
        assertFalse(diff.text.contains("删除 |"))
        assertTrue((diff.text as Spanned).getSpans(0,diff.text.length,BackgroundColorSpan::class.java).isEmpty())
        apply("left")
        assertFalse(diff.isAttachedToWindow)
    }
}
