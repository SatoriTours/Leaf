package dev.leaf.testlists

import android.content.res.Configuration
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.widget.EditText
import androidx.recyclerview.widget.RecyclerView
import dev.leaf.runtime.LeafRuntime
import dev.leaf.runtime.LeafView
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import java.io.File
import kotlin.math.roundToInt

// Actual LeafView.stageNative/applyNative/geometryNative and Android layout,
// with bytes from test_android_layout_parity. No JNI owner or device claim.
@RunWith(RobolectricTestRunner::class)
@Config(sdk=[34])
class LayoutParityTest {
    private val frames get() = File(checkNotNull(System.getProperty("leaf.layout.frames")))
    private fun view(dpi:Int):LeafView {
        val app=RuntimeEnvironment.getApplication()
        val ctx=app.createConfigurationContext(Configuration(app.resources.configuration).apply { densityDpi=dpi })
        val owner=LeafRuntime::class.java.getDeclaredConstructor(Long::class.javaPrimitiveType)
            .apply {isAccessible=true}.newInstance(0L)
        assertEquals(dpi/160.0,ctx.resources.displayMetrics.density.toDouble(),0.0)
        return LeafView(ctx,owner)
    }
    private fun layout(v:View,w:Int,h:Int) {
        v.measure(View.MeasureSpec.makeMeasureSpec(w,View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(h,View.MeasureSpec.EXACTLY))
        v.layout(0,0,w,h)
    }
    private fun rows(dpi:Int,mode:String) {
        val v=view(dpi)
        val scale=v.resources.displayMetrics.density.toDouble()
        fun px(n:Double)=(n*scale).roundToInt()
        v.stageNative(File(frames,"$mode-init.lav").readBytes())
        assertEquals(0,v.childCount)
        v.applyNative()
        layout(v,px(100.0),px(80.0))
        val list=v.findViewWithTag<RecyclerView>("list")
        val original=v.findViewWithTag<View>("action0")
        v.bindNative(File(frames,"$mode-init.lav").readBytes())
        v.geometryNative(File(frames,"$mode-scroll.lav").readBytes())
        layout(v,px(100.0),px(80.0))
        assertSame(original,v.findViewWithTag("action0"))
        val step=if(mode=="variable")60.0 else 32.0
        val edge=px(4.25-8.5+step)-px(4.25)
        val h0=list.findViewHolderForAdapterPosition(0)!!.itemView
        val h1=list.findViewHolderForAdapterPosition(1)!!.itemView
        println("dpi=$dpi $mode holder0=[${h0.top},${h0.bottom}) holder1=[${h1.top},${h1.bottom}) seam=$edge")
        assertEquals(0,h0.top)
        assertEquals(edge,h0.bottom)
        assertEquals(edge,h1.top)
        assertEquals(px(75.75)-px(4.25),list.getChildAt(list.childCount-1).let {
            // Variable third row is deliberately materialized but offscreen.
            if(mode=="variable")h1.bottom else it.bottom
        })
        assertEquals(px(-4.25)-px(4.25),original.top+(original.parent as View).top+h0.top)
        assertSame(h0,list.findChildViewUnder(8f,(edge-1).toFloat()))
        assertSame(h1,list.findChildViewUnder(8f,edge.toFloat()))
        val hit=mutableListOf<String>()
        for(i in 0..1)v.findViewWithTag<View>("action$i").setOnTouchListener { w,e ->
            if(e.actionMasked==MotionEvent.ACTION_DOWN)hit.add(w.tag as String)
            true
        }
        for(y in listOf(edge-1,edge)) for(action in listOf(MotionEvent.ACTION_DOWN,MotionEvent.ACTION_UP)) {
            val e=MotionEvent.obtain(1,1,action,8f,y.toFloat(),0)
            try {list.dispatchTouchEvent(e)} finally {e.recycle()}
        }
        assertEquals(listOf("action0","action1"),hit)
        if(mode=="editor") {
            val editor=original as EditText
            editor.setText("abcdef")
            editor.setSelection(1,4)
            assertTrue(editor.requestFocus())
            v.geometryNative(File(frames,"editor-parked.lav").readBytes())
            layout(v,px(100.0),px(80.0))
            assertSame(editor,v.findViewWithTag("action0"))
            assertTrue(editor.hasFocus())
            assertEquals(1,editor.selectionStart);assertEquals(4,editor.selectionEnd)
            assertTrue(editor.clipBounds!!.isEmpty)
            val parked=list.findViewHolderForAdapterPosition(0)!!.itemView
            assertTrue(parked.bottom<=0)
            assertNotSame(parked,list.findChildViewUnder(8f,0f))
        }
    }
    private fun ordinary(dpi:Int) {
        val v=view(dpi)
        val scale=v.resources.displayMetrics.density.toDouble()
        fun px(n:Double)=(n*scale).roundToInt()
        fun apply(stage:String) {
            v.stageNative(File(frames,"ordinary-$stage.lav").readBytes());v.applyNative()
            layout(v,px(100.0),px(100.0))
        }
        apply("init")
        val root=v.getChildAt(0) as ViewGroup
        val shrunk=root.getChildAt(0) as ViewGroup
        val space=root.getChildAt(1) as ViewGroup
        val a=shrunk.getChildAt(0); val b=shrunk.getChildAt(1)
        val x=space.getChildAt(0); val y=space.getChildAt(1)
        fun edges(v:View,l:Double,r:Double) {
            assertEquals(px(l),v.left);assertEquals(px(r),v.right)
        }
        edges(a,0.0,40.0);edges(b,45.0,75.0)
        edges(x,16.3125,26.3125);edges(y,64.9375,74.9375)
        apply("update")
        assertSame(a,shrunk.getChildAt(0));assertSame(x,space.getChildAt(0))
        edges(a,0.0,35.0);edges(b,40.0,55.0)
        edges(x,21.75,31.75);edges(y,59.5,69.5)
        assertEquals(px(18.0),a.height);assertEquals(px(18.0),b.height)
    }
    @Test fun ordinaryAtMdpi()=ordinary(160)
    @Test fun ordinaryAtFractionalDensity()=ordinary(240)
    @Test fun retainedEditorHitAndParking()=rows(240,"editor")
    @Test fun fixedAtMdpi()=rows(160,"fixed")
    @Test fun fixedAtFractionalDensity()=rows(240,"fixed")
    @Test fun measuredVariableAtFractionalDensity()=rows(240,"variable")
}
