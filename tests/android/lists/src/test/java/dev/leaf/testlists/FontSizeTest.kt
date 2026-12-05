package dev.leaf.testlists

import android.content.res.Configuration
import android.graphics.Typeface
import android.view.View
import android.view.ViewGroup
import android.widget.*
import androidx.recyclerview.widget.RecyclerView
import dev.leaf.runtime.LeafRuntime
import dev.leaf.runtime.LeafView
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import kotlin.math.roundToInt

@RunWith(RobolectricTestRunner::class)
@Config(sdk=[34],shadows=[InputSink::class],instrumentedPackages=["dev.leaf.runtime"])
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class FontSizeTest {
    private fun bytes(name:String)=File(System.getProperty("leaf.layout.frames"),"$name.lav").readBytes()
    private fun host(dpi:Int,themed:Boolean=false,afterApply:((LeafView)->Unit)?=null):LeafView {
        val app=RuntimeEnvironment.getApplication()
        val config=app.createConfigurationContext(Configuration(app.resources.configuration).apply {
            densityDpi=dpi; fontScale=1.6f
        })
        val ctx=if(themed) android.view.ContextThemeWrapper(config,R.style.WeightTestTheme) else config
        val owner=LeafRuntime::class.java.getDeclaredConstructor(Long::class.javaPrimitiveType)
            .apply {isAccessible=true}.newInstance(1L)
        return if(afterApply==null) LeafView(ctx,owner) else object:LeafView(ctx,owner) {
            override fun applyNative(){super.applyNative();afterApply(this)}
        }
    }
    private fun apply(v:LeafView,name:String){v.stageNative(bytes(name));v.applyNative()}
    private fun widgets(v:LeafView):List<TextView> {
        val root=v.getChildAt(0) as ViewGroup
        return (0..3).map {root.getChildAt(it) as TextView}
    }
    private fun sizes(dpi:Int) {
        var reject=false
        val v=host(dpi) { live ->
            if(reject){
                assertTrue(widgets(live).all {it.textSize==48f*(dpi/160f)})
                error("failed after installing candidate size")
            }
        }
        val density=dpi/160.0
        apply(v,"theme")
        val controls=widgets(v)
        val ctx=v.context
        val defaults=listOf(TextView(ctx),Button(ctx),EditText(ctx).apply {setSingleLine(true)},
            EditText(ctx).apply {setSingleLine(false)}).map {it.textSize}
        println("dpi=$dpi fontScale="+ctx.resources.configuration.fontScale+" theme px="+defaults)
        assertEquals(defaults,controls.map {it.textSize})
        assertEquals(1.6f,ctx.resources.configuration.fontScale,0f)
        val e=controls[3] as EditText
        val editable=e.text
        assertTrue(e.requestFocus());e.setSelection(1,3)
        apply(v,"styled")
        for(i in controls.indices){
            assertSame(controls[i],widgets(v)[i])
            assertEquals(23.5*density,controls[i].textSize.toDouble(),0.001)
        }
        apply(v,"repeat")
        assertSame(editable,e.text);assertEquals(1,e.selectionStart);assertEquals(3,e.selectionEnd);assertTrue(e.hasFocus())
        fun compareMeasure(size:String){
            val w=(210*density).roundToInt();val h=(200*density).roundToInt()
            for((i,kind) in listOf("text","button","input","multi").withIndex()){
                val widget=widgets(v)[i]
                widget.measure(View.MeasureSpec.makeMeasureSpec(w,View.MeasureSpec.AT_MOST),
                    View.MeasureSpec.makeMeasureSpec(h,View.MeasureSpec.AT_MOST))
                val detached=v.measureNative(bytes("measure-$kind-$size"),210.0,200.0)
                assertArrayEquals(kind,doubleArrayOf(widget.measuredWidth/density,widget.measuredHeight/density),detached,0.001)
            }
        }
        compareMeasure("23.5")
        // Prove a value acknowledgement/metadata refresh does not reinstall a
        // font. A host-side change makes an unintended setter observable.
        e.setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX,47.25f)
        apply(v,"repeat")
        assertEquals(47.25f,e.textSize,0f)
        e.text.append("!") // native draft; this style-only op has no model write
        e.setSelection(2,4);apply(v,"large")
        assertSame(editable,e.text);assertEquals("body😀\nline!",e.text.toString())
        assertEquals(2,e.selectionStart);assertEquals(4,e.selectionEnd);assertTrue(e.hasFocus())
        apply(v,"removed")
        assertEquals(defaults,widgets(v).map {it.textSize})
        assertSame(editable,e.text);assertEquals("body😀\nline!",editable.toString())
        assertEquals(2,e.selectionStart);assertEquals(4,e.selectionEnd)
        // Restore the accepted pre-failure tree from the typed adapter, not
        // the current draft. Rebuild is allowed on this recovery path only.
        v.replayNative(bytes("replay"))
        reject=true
        val err=assertThrows(IllegalStateException::class.java){apply(v,"failed")}
        assertEquals("failed after installing candidate size",err.message)
        reject=false
        v.replayNative(bytes("replay"))
        assertEquals("body😀\nline",widgets(v)[3].text.toString())
        assertTrue(widgets(v).all { it.textSize==23.5f*density.toFloat() })
        apply(v,"removed");assertEquals(defaults,widgets(v).map {it.textSize})
        compareMeasure("13.0")
        assertTrue(v.measureNative(bytes("v6"),210.0,200.0)[1]>0)
    }
    @Test fun mdpi()=sizes(160)
    @Test fun fractionalDensity()=sizes(240)
    @Test fun sameValueAcknowledgementKeepsNativeEditorAndFont() {
        for(prefix in listOf("","weight-")) {
            val v=host(240)
            v.bindNative(bytes(prefix+"ack-create"));v.activityMount=1;apply(v,prefix+"ack-create")
            v.editorsActiveNative(true);InputSink.facts.clear()
            val editor=(v.getChildAt(0) as ViewGroup).getChildAt(0) as EditText
            assertTrue(editor.requestFocus());editor.setSelection(4)
            val editable=editor.text
            assertTrue(editor.onCreateInputConnection(android.view.inputmethod.EditorInfo())!!.commitText("🧪",1))
            assertEquals("seed🧪",InputSink.facts.single().value)
            assertEquals(1L,InputSink.facts.single().binding)
            if(prefix.isNotEmpty())assertEquals(600,editor.typeface.weight)
            editor.typeface=Typeface.MONOSPACE
            val sentinel=editor.typeface
            editor.setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX,42.75f)
            apply(v,prefix+"ack-update")
            assertSame(editor,(v.getChildAt(0) as ViewGroup).getChildAt(0))
            assertSame(editable,editor.text);assertEquals("seed🧪",editor.text.toString())
            assertEquals(6,editor.selectionStart);assertEquals(6,editor.selectionEnd)
            assertTrue(editor.hasFocus());assertEquals(1,InputSink.facts.size)
            assertSame(sentinel,editor.typeface)
            assertEquals(42.75f,editor.textSize,0f)
        }
    }
    @Test fun previousWireUsesStockThemeMeasurements() {
        val v=host(240);val density=1.5
        val spec=View.MeasureSpec.makeMeasureSpec(300,View.MeasureSpec.AT_MOST)
        for(version in 1..6) {
            val peer=if(version==1) TextView(v.context) else EditText(v.context).apply {setSingleLine(version!=6)}
            peer.text="Legacy";peer.measure(spec,spec)
            val measured=v.measureNative(bytes("legacy-$version"),200.0,200.0)
            assertArrayEquals("LAV$version",doubleArrayOf(peer.measuredWidth/density,peer.measuredHeight/density),measured,0.001)
        }
    }
    @Test fun malformedSizeRejectedBeforeMutation() {
        val v=host(160);apply(v,"theme")
        val before=widgets(v)
        val src=bytes("styled")
        // First update is a text/button/input: find its 23.5 word and prove
        // all malformed values fail during stage, without touching the View.
        val word=ByteBuffer.allocate(8).order(ByteOrder.LITTLE_ENDIAN).putDouble(23.5).array()
        val at=(0..src.size-8).first {src.copyOfRange(it,it+8).contentEquals(word)}
        for(n in listOf(-1.0,0.5,257.0,Double.NaN,Double.POSITIVE_INFINITY)) {
            val data=src.clone()
            ByteBuffer.wrap(data).order(ByteOrder.LITTLE_ENDIAN).putDouble(at,n)
            val px=before.map {it.textSize}
            assertThrows(IllegalArgumentException::class.java){v.stageNative(data)}
            assertEquals(px,widgets(v).map {it.textSize});assertEquals(before,widgets(v))
        }
    }
    @Test fun hostAutoSizeCannotSilentlyIgnoreExplicitSize() {
        val v=host(160);apply(v,"theme");val label=widgets(v)[0]
        label.setAutoSizeTextTypeWithDefaults(TextView.AUTO_SIZE_TEXT_TYPE_UNIFORM)
        val before=label.textSize
        label.setTextSize(android.util.TypedValue.COMPLEX_UNIT_DIP,23.5f)
        assertEquals(before,label.textSize,0f) // Android silently ignores a manual size.
        assertThrows(IllegalStateException::class.java){v.stageNative(bytes("styled"))}
        assertEquals(before,label.textSize,0f)
        assertEquals(TextView.AUTO_SIZE_TEXT_TYPE_UNIFORM,label.autoSizeTextType)
    }
    @Test fun measureVariableRow() {
        val v=host(160)
        val heights=listOf("12.0","40.0").map {v.measureNative(bytes("measure-text-$it"),240.0,300.0)[1]}
        assertTrue(heights[1]>heights[0])
        println("LEAF_ROW_HEIGHTS="+heights.joinToString(","))
    }
    @Test fun measuredVariableRowChangesHolder() {
        val v=host(160)
        for((i,size) in listOf("12.0","40.0").withIndex()) {
            apply(v,"list-native-$i")
            val exact=View.MeasureSpec.EXACTLY
            v.measure(View.MeasureSpec.makeMeasureSpec(240,exact),View.MeasureSpec.makeMeasureSpec(300,exact))
            v.layout(0,0,240,300)
            val list=v.findViewWithTag<RecyclerView>("list")
            val row=v.findViewWithTag<TextView>("row")
            val measured=v.measureNative(bytes("measure-text-$size"),240.0,300.0)
            assertEquals(size.toFloat(),row.textSize,0f)
            assertEquals(measured[1].roundToInt(),list.findViewHolderForAdapterPosition(0)!!.itemView.height)
        }
    }

    @Test fun exactWeightKeepsEachThemedFaceAndLiveEditor() {
        var reject=false
        val v=host(160,themed=true) { live ->
            if(reject) {
                // All four candidate weights were removed before the exception.
                assertFalse(widgets(live).any { it.typeface?.weight==600 })
                error("after weight write")
            }
        }
        apply(v,"weight-theme")
        val original=widgets(v)
        val themes=original.map {it.typeface}
        val sizes=original.map {it.textSize}
        assertTrue(themes[0].isItalic)
        println("theme weights="+themes.map {it?.weight}+" italic="+themes.map {it?.isItalic})
        val editor=original.last() as EditText
        val editable=editor.text
        assertNull(editor.typeface)
        val inputType=editor.inputType;val imeOptions=editor.imeOptions
        assertTrue(editor.requestFocus());editor.setSelection(6,1)
        for((name,weight) in listOf("normal" to 400,"medium" to 500,"together" to 600,
            "size-only" to 0,"weight-only" to 700,"removed" to 0)) {
            apply(v,"weight-"+name)
            for((i,widget) in widgets(v).withIndex()) {
                assertSame(original[i],widget)
                if(weight==0)assertSame(themes[i],widget.typeface) else {
                    assertEquals(weight,widget.typeface.weight)
                    assertSame(Typeface.create(themes[i],weight,themes[i]?.isItalic ?: false),widget.typeface)
                }
                assertEquals(if(name=="together" || name=="size-only")23.5f else sizes[i],widget.textSize,0f)
                if(weight==600) {
                    val spec=View.MeasureSpec.makeMeasureSpec(200,View.MeasureSpec.AT_MOST)
                    widget.measure(spec,spec)
                    val kind=listOf("text","button","input","multi")[i]
                    val m=v.measureNative(bytes("weight-weightSemibold-measure-$kind-23.5"),200.0,200.0)
                    assertArrayEquals(doubleArrayOf(widget.measuredWidth.toDouble(),widget.measuredHeight.toDouble()),m,0.001)
                }
            }
            assertSame(editable,editor.text);assertEquals("body😀\nline",editor.text.toString())
            assertEquals(inputType,editor.inputType);assertEquals(imeOptions,editor.imeOptions)
            assertTrue(editor.hasFocus());assertEquals(6,editor.selectionStart);assertEquals(1,editor.selectionEnd)
        }
        v.replayNative(bytes("weight-replay"))
        reject=true
        assertEquals("after weight write",assertThrows(IllegalStateException::class.java) {
            apply(v,"weight-size-only")
        }.message)
        reject=false
        v.replayNative(bytes("weight-replay"))
        assertTrue(widgets(v).all {it.typeface.weight==600 && it.textSize==23.5f})
        assertEquals("body😀\nline",widgets(v).last().text.toString())
        apply(v,"weight-size-only")
        for((i,w) in widgets(v).withIndex())assertSame(themes[i],w.typeface)
    }

    @Test fun rejectsMalformedWeightOrVersionBeforeWriting() {
        val v=host(160);apply(v,"weight-theme")
        val views=widgets(v);val faces=views.map {it.typeface}
        val frame=bytes("weight-together")
        val buf=ByteBuffer.wrap(frame).order(ByteOrder.LITTLE_ENDIAN)
        val at=(0..frame.size-12).first {buf.getDouble(it)==23.5}+8
        for(n in listOf(-1,1,399,450,800)) {
            buf.putInt(at,n)
            assertThrows(IllegalArgumentException::class.java){v.stageNative(frame)}
        }
        buf.putInt(at,600)
        frame[3]='9'.code.toByte()
        assertThrows(IllegalArgumentException::class.java){v.stageNative(frame)}
        val invalidKind=bytes("weight-weightSemibold-measure-text-23.5")
        // Single op: replace text with checkbox, which has no size or weight words.
        ByteBuffer.wrap(invalidKind).order(ByteOrder.LITTLE_ENDIAN).putInt(60,5)
        assertThrows(IllegalArgumentException::class.java){v.measureNative(invalidKind,100.0,100.0)}
        assertEquals(views,widgets(v));assertEquals(faces,widgets(v).map {it.typeface})
    }
}
