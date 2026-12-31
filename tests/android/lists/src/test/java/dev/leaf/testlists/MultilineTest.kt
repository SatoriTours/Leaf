package dev.leaf.testlists

import android.content.res.AssetManager
import dev.leaf.runtime.AndroidCall
import android.text.InputType
import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup
import android.view.inputmethod.BaseInputConnection
import java.nio.ByteBuffer
import java.nio.ByteOrder
import android.view.inputmethod.EditorInfo
import android.widget.EditText
import dev.leaf.runtime.AndroidViewsBridge
import dev.leaf.runtime.LeafRuntime
import dev.leaf.runtime.LeafView
import java.io.File
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements

// Only the outbound native call is recorded. The View, Editable, Android key
// listener, InputConnection and LeafView's dispatch/UTF-8 conversion are real.
data class InputFact(val kind:Int,val value:String,val phase:Int,val anchor:Int,val caret:Int,
                     val handle:Long,val binding:Long,val seq:Long)
@Implements(value=AndroidViewsBridge::class,isInAndroidSdk=false)
class InputSink {
    @Implementation fun loadRuntime(name:String){}
    companion object { var next=0;var pendingWork=false;val sizes=mutableListOf<Int>();val facts=mutableListOf<InputFact>();val checks=mutableListOf<String>();val clicks=mutableListOf<Long>();val eventRevisions=mutableListOf<Long>();val phases=mutableListOf<Int>();val backPhases=mutableListOf<Int>() }
    @Implementation fun createOwnerWithResources(a:AssetManager,data:ByteArray,cache:ByteArray)=AndroidCall().apply {owner=1}
    @Implementation fun attach(owner:Long,view:LeafView,w:Double,h:Double,scale:Double)=AndroidCall().apply {mount=7}
    @Implementation fun close(owner:Long){}
    @Implementation fun resizeResult(owner:Long,mount:Long,w:Double,h:Double):AndroidCall {
        sizes+=h.toInt()
        return AndroidCall().apply {status=next;if(status!=0)failure=IllegalStateException("injected apply")}
    }
    @Implementation fun back(owner:Long,a:Long,s:Long,m:Long,h:Long,q:Long,r:Long,b:Long,
        request:Long,router:Long,history:Long,current:Long,previous:Long,depth:Int,p:Int):Boolean {
        backPhases+=p;return true
    }
    @Implementation fun phase(owner:Long,m:Long,p:Int):Boolean {phases+=p;return true}
    @Implementation fun pending(owner:Long,m:Long):Boolean=pendingWork
    @Implementation fun event(owner:Long,a:Long,s:Long,m:Long,h:Long,q:Long,r:Long,b:Long,k:Int):Boolean {
        clicks+=h;eventRevisions+=r;return true
    }
    @Implementation fun checkState(owner:Long,a:Long,s:Long,m:Long,h:Long,q:Long,r:Long,b:Long,state:Int):Boolean {
        checks+="tri:$state";return true
    }
    @Implementation fun checked(owner:Long,a:Long,s:Long,m:Long,h:Long,q:Long,r:Long,b:Long,value:Boolean):Boolean {
        checks+="checked:$value";return true
    }
    @Implementation
    fun protect(owner:Long,activityMount:Long,session:Long,eventMount:Long,handle:Long,
                sequence:Long,revision:Long,binding:Long,reasons:Int):Boolean = true
    @Implementation
    fun input(owner:Long,activityMount:Long,session:Long,eventMount:Long,handle:Long,
              sequence:Long,revision:Long,binding:Long,kind:Int,value:ByteArray,phase:Int,
              anchor:Int,caret:Int):Boolean {
        facts+=InputFact(kind,value.decodeToString(),phase,anchor,caret,handle,binding,sequence)
        return true
    }
}

@RunWith(RobolectricTestRunner::class)
@Config(sdk=[34],shadows=[InputSink::class],instrumentedPackages=["dev.leaf.runtime"])
class MultilineTest {
    private fun bytes(name:String)=File(System.getProperty("leaf.layout.frames"),"$name.lav").readBytes()
    private fun mount(frame:String):LeafView {
        InputSink.facts.clear()
        val owner=LeafRuntime::class.java.getDeclaredConstructor(Long::class.javaPrimitiveType)
            .apply {isAccessible=true}.newInstance(11L)
        val view=LeafView(RuntimeEnvironment.getApplication(),owner)
        val data=bytes(frame)
        view.bindNative(data);view.activityMount=1
        view.stageNative(data);assertEquals(0,view.childCount);view.applyNative()
        view.editorsActiveNative(true)
        return view
    }
    private fun host(frame:String):Pair<LeafView,EditText> {
        val v=mount(frame)
        return v to ((v.getChildAt(0) as ViewGroup).getChildAt(0) as EditText)
    }
    @Test fun oldAndNewSingleLineDone() {
        for(frame in listOf("single","new-single"))singleDone(frame)
    }
    private fun singleDone(frame:String) {
        val (_,e)=host(frame)
        assertEquals(0,e.inputType and InputType.TYPE_TEXT_FLAG_MULTI_LINE)
        assertEquals(EditorInfo.IME_ACTION_DONE,e.imeOptions and EditorInfo.IME_MASK_ACTION)
        e.onEditorAction(EditorInfo.IME_ACTION_DONE)
        assertEquals(listOf(2),InputSink.facts.map {it.kind})
        assertEquals("种😀",InputSink.facts.single().value)
        assertEquals(1L,InputSink.facts.single().binding)
    }

    @Test fun nativeEnterAcknowledgementAndModeRefusal() {
        val (v,e)=host("multi")
        assertTrue(e.inputType and InputType.TYPE_TEXT_FLAG_MULTI_LINE != 0)
        assertEquals(EditorInfo.IME_ACTION_NONE,e.imeOptions and EditorInfo.IME_MASK_ACTION)
        assertTrue(e.requestFocus());e.setSelection(3)
        val editable=e.text
        for(action in listOf(KeyEvent.ACTION_DOWN,KeyEvent.ACTION_UP))
            e.dispatchKeyEvent(KeyEvent(action,KeyEvent.KEYCODE_ENTER))
        assertEquals("种😀\n",e.text.toString())
        assertEquals(listOf(1),InputSink.facts.map {it.kind})
        val ic=e.onCreateInputConnection(EditorInfo())!!
        assertTrue(ic.commitText("B\r\nC",1))
        val latest=InputSink.facts.last()
        assertEquals("种😀\nB\r\nC",latest.value)
        assertEquals(8,latest.caret)
        val count=InputSink.facts.size
        val data=bytes("update")
        v.stageNative(data);v.applyNative()
        assertSame(e,(v.getChildAt(0) as ViewGroup).getChildAt(0))
        assertSame(editable,e.text);assertTrue(e.hasFocus())
        assertEquals(count,InputSink.facts.size)
        assertEquals(8,e.selectionEnd)
        // One input update, no list/nav metadata. Locate the V6 extension
        // independently of the Kotlin parser, after the four LAV2 strings.
        val b=ByteBuffer.wrap(data).order(ByteOrder.LITTLE_ENDIAN)
        b.position(36+36) // tag, handle, parent, index, kind, enabled, click (36 bytes)
        for(i in 0..3){val n=b.int;b.position(b.position()+n)}
        val index=b.position()+12+8+8 // V3 checked/progress, V4 and V5 presence words
        assertEquals(1,b.getInt(index))
        b.putInt(index,3)
        assertThrows(IllegalArgumentException::class.java){v.stageNative(data)}
        b.putInt(index,0)
        val failure=assertThrows(IllegalStateException::class.java){v.stageNative(data)}
        assertTrue(failure.message.orEmpty().contains("new key"))
        assertSame(editable,e.text);assertTrue(e.hasFocus());assertEquals(8,e.selectionEnd)
        assertEquals(count,InputSink.facts.size)
    }
    @Test fun composingPauseResumeAndUtf16Selection() {
        val (v,e)=host("multi")
        e.requestFocus()
        val ic=e.onCreateInputConnection(EditorInfo())!!
        e.setSelection(1,3) // select the entire supplementary character
        assertTrue(ic.setComposingText("甲😀",1))
        assertTrue(BaseInputConnection.getComposingSpanStart(e.text)>=0)
        assertEquals(1,InputSink.facts.last().phase)
        assertEquals(4,InputSink.facts.last().caret)
        val n=InputSink.facts.size
        v.editorsActiveNative(false)
        assertTrue(ic.finishComposingText())
        assertTrue(ic.commitText("\n尾",1))
        assertEquals(n,InputSink.facts.size)
        v.editorsActiveNative(true)
        val f=InputSink.facts.last()
        assertEquals(n+1,InputSink.facts.size);assertEquals(4,f.phase)
        assertEquals("种甲😀\n尾",f.value);assertEquals(6,f.anchor);assertEquals(6,f.caret)
        assertTrue(f.seq>InputSink.facts.first().seq)
    }
    @org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
    @Test fun probeWrapAndFixedViewport() {
        val (v,e)=host("multi")
        val text="中😀0123456789中😀0123456789\n二\r\n三"
        e.setText(text)
        val scale=e.resources.displayMetrics.density
        val width=(80*scale).toInt()
        val offered=(300*scale).toInt()
        fun spec(n:Int,mode:Int)=View.MeasureSpec.makeMeasureSpec(n,mode)
        e.measure(spec(width,View.MeasureSpec.AT_MOST),spec(offered,View.MeasureSpec.AT_MOST))
        val m=v.measureNative(bytes("long-measure"),80.0,300.0)
        assertEquals(e.measuredWidth/scale.toDouble(),m[0],0.001)
        assertEquals(e.measuredHeight/scale.toDouble(),m[1],0.001)
        val h=(42*scale).toInt()
        e.measure(spec(width,View.MeasureSpec.EXACTLY),spec(h,View.MeasureSpec.EXACTLY))
        e.layout(0,0,width,h)
        assertEquals(h,e.height);assertTrue("lines=${e.lineCount} layoutWidth=${e.layout.width} measured=${e.measuredWidth}",e.lineCount>3)
        assertTrue(e.canScrollVertically(1))
    }

    @Test fun composingConflictAndResetKeepViewButInvalidateOldConnection() {
        val (v,e)=host("strict-init")
        assertTrue(e.requestFocus());e.selectAll()
        val ic=e.onCreateInputConnection(EditorInfo())!!
        assertTrue(ic.setComposingText("拼😀",1))
        val edit=e.text
        val fact=InputSink.facts.last()
        v.stageNative(bytes("deferred"));v.applyNative()
        assertSame(edit,e.text);assertEquals("拼😀",e.text.toString())
        assertTrue(BaseInputConnection.getComposingSpanStart(e.text)>=0)
        assertEquals(fact,InputSink.facts.last())
        assertTrue(ic.finishComposingText())
        val n=InputSink.facts.size
        v.editNative(bytes("settle"))
        assertEquals("外部😀\r\n次行",e.text.toString())
        v.stageNative(bytes("reset-stage"));v.applyNative()
        v.editNative(bytes("reset-effects"))
        assertEquals("新😀\n尾",e.text.toString());assertEquals(5,e.selectionEnd)
        assertSame(e,(v.getChildAt(0) as ViewGroup).getChildAt(0))
        assertTrue(e.hasFocus());assertFalse(ic.commitText("stale",1))
        assertEquals(n,InputSink.facts.size)
        assertTrue(e.onCreateInputConnection(EditorInfo())!!.commitText("!",1))
        val last=InputSink.facts.last()
        assertEquals(fact.handle,last.handle);assertEquals(2L,last.binding)
        assertEquals("新😀\n尾!",last.value)
    }
    @Test fun protectedMultilineRowKeepsItsEditorAndComposition() {
        val v=mount("list-init")
        fun layout(){
            v.measure(View.MeasureSpec.makeMeasureSpec(300,View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(96,View.MeasureSpec.EXACTLY))
            v.layout(0,0,300,96)
        }
        fun apply(name:String){v.stageNative(bytes(name));v.applyNative();layout()}
        fun editors(view:View):List<EditText> = when(view){
            is EditText -> listOf(view)
            is ViewGroup -> (0 until view.childCount).flatMap {editors(view.getChildAt(it))}
            else -> emptyList()
        }
        apply("list-rows")
        val e=editors(v).single {it.text.toString()=="0"}
        assertTrue(e.requestFocus());e.selectAll()
        val ic=e.onCreateInputConnection(EditorInfo())!!
        assertTrue(ic.setComposingText("列😀",1))
        val editable=e.text
        v.geometryNative(bytes("list-park"));layout()
        apply("list-recycle")
        assertSame(e,editors(v).single {it.text===editable});assertTrue(e.hasFocus())
        assertTrue(e.clipBounds!!.isEmpty);assertEquals(3,e.selectionEnd)
        assertTrue(BaseInputConnection.getComposingSpanStart(e.text)>=0)
        ic.finishComposingText();e.clearFocus()
        apply("list-release")
        assertFalse(editors(v).contains(e))
        val count=InputSink.facts.size
        ic.commitText("late",1)
        assertEquals(count,InputSink.facts.size)
    }
}
