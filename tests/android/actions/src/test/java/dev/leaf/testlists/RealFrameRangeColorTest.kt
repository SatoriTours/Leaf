package dev.leaf.testlists

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.os.Looper
import android.os.SystemClock
import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.inputmethod.EditorInfo
import android.widget.EditText
import android.widget.RadioButton
import android.widget.SeekBar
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
import android.view.accessibility.AccessibilityNodeInfo

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk=[34],qualifiers="w360dp-h700dp-mdpi",shadows=[ActionSink::class],instrumentedPackages=["dev.leaf.runtime"])
class RealFrameRangeColorTest {
    private lateinit var controller:ActivityController<BackTestActivity>
    private lateinit var dir:File
    private val leaf:LeafView get()=controller.get().leaf()
    @After fun clean(){
        if(::controller.isInitialized){leaf.disposeNative();controller.stop().destroy()}
    }
    private fun View.all():List<View> = listOf(this)+if(this is ViewGroup)
        (0 until childCount).flatMap{getChildAt(it).all()} else emptyList()
    private fun widget(key:String)=leaf.all().single{
        it.tag?.toString()?.endsWith("/k:${key.toByteArray().size}:$key")==true
    }
    private fun frame(name:String,i:Int=0)=File(dir,"$name-$i.lav").readBytes()
    private fun apply(name:String){
        repeat(File(dir,"$name.count").readText().toInt()){i->
            leaf.stageNative(frame(name,i));leaf.applyNative()
        }
        File(dir,"$name.effects").takeIf{it.exists()}?.let { index->
            repeat(index.readText().toInt()){i->leaf.editNative(frame("$name-edit",i))}
        }
        val decor=controller.get().window.decorView
        decor.measure(View.MeasureSpec.makeMeasureSpec(360,View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(700,View.MeasureSpec.EXACTLY))
        decor.layout(0,0,360,700)
        shadowOf(Looper.getMainLooper()).idle()
    }
    private fun start(abi:Int,demo:String){
        dir=File(checkNotNull(System.getenv("LEAF_RANGE_COLOR_FRAMES")),"$abi-$demo")
        controller=Robolectric.buildActivity(BackTestActivity::class.java).create().start().postCreate(null).visible()
        controller.get().mountNow()
        controller.windowFocusChanged(true)
        leaf.bindNative(frame("directory"))
        leaf.editorsActiveNative(true)
        ActionSink.reset()
        for(name in File(dir,"directory-batches.txt").readLines())apply(name)
    }
    private fun label(value:String)=leaf.all().filterIsInstance<TextView>().single{it.text.toString()==value}
    private fun key(code:Int,modifier:Int=0){
        val now=SystemClock.uptimeMillis()
        leaf.dispatchKeyEvent(KeyEvent(now,now,KeyEvent.ACTION_DOWN,code,0,modifier))
        leaf.dispatchKeyEvent(KeyEvent(now,now+1,KeyEvent.ACTION_UP,code,0,modifier))
        shadowOf(Looper.getMainLooper()).idle()
    }
    private fun type(edit:EditText,value:String,name:String){
        val connection=checkNotNull(edit.onCreateInputConnection(EditorInfo()))
        val before=ActionSink.inputs.size
        edit.selectAll()
        assertTrue(connection.commitText(value,1))
        assertEquals(before+1,ActionSink.inputs.size)
        assertEquals(value,ActionSink.inputs.last().value)
        apply(name)
    }
    private fun click(key:String,name:String){
        val checks=ActionSink.checks.size
        val clicked=widget(key).performClick()
        assertTrue(clicked || ActionSink.checks.size==checks+1)
        apply(name)
    }
    private fun EditText.value(s:String)=assertEquals(s,text.toString())

    private fun gesture(view:View,end:Float,start:Float=end,mouse:Boolean=false,cancel:Boolean=false){
        val now=SystemClock.uptimeMillis()
        for((i,action) in listOf(MotionEvent.ACTION_DOWN,MotionEvent.ACTION_MOVE,
            if(cancel)MotionEvent.ACTION_CANCEL else MotionEvent.ACTION_UP).withIndex()){
            val event=MotionEvent.obtain(now,now+i,action,if(i==0)start else end,view.height/2f,0)
            event.source=if(mouse)InputDevice.SOURCE_MOUSE else InputDevice.SOURCE_TOUCHSCREEN
            try{view.dispatchTouchEvent(event)}finally{event.recycle()}
        }
        shadowOf(Looper.getMainLooper()).idle()
    }

    @Test fun rangePresentsAcceptedProgressAfterKeysMouseTouchAndRefusal(){
        start(15,"slider")
        val slider=widget("p3-slider") as SeekBar
        assertEquals(20,slider.max)
        assertEquals(13,slider.progress)
        assertTrue(slider.requestFocusFromTouch())
        key(KeyEvent.KEYCODE_DPAD_RIGHT)
        assertEquals(listOf(70),ActionSink.ranges)
        assertEquals(13,slider.progress)
        apply("step")
        assertEquals(14,slider.progress)
        assertSame(slider,leaf.findFocus())
        gesture(slider,0f,slider.width/2f,mouse=true)
        assertEquals(0,ActionSink.ranges.last())
        assertEquals(14,slider.progress)
        apply("min")
        assertEquals(0,slider.progress)
        key(KeyEvent.KEYCODE_MOVE_END)
        assertEquals(100,ActionSink.ranges.last())
        apply("max")
        assertEquals(20,slider.progress)
        val count=ActionSink.ranges.size
        key(KeyEvent.KEYCODE_DPAD_RIGHT)
        gesture(slider,0f,start=slider.width-1f,cancel=true)
        assertEquals(count,ActionSink.ranges.size)
        assertEquals(20,slider.progress)
        click("p3-accept","refuse-mode")
        val x=slider.paddingLeft+(slider.width-slider.paddingLeft-slider.paddingRight)*0.25f
        gesture(slider,x,start=slider.width-1f)
        assertEquals(25,ActionSink.ranges.last())
        assertEquals(20,slider.progress)
        apply("refused")
        assertEquals(20,slider.progress)
        click("p3-read-only","read-only")
        val readOnly=slider.createAccessibilityNodeInfo()
        assertEquals(100f,readOnly.rangeInfo.current,0.0f)
        assertFalse(readOnly.actionList.contains(AccessibilityNodeInfo.AccessibilityAction.ACTION_SET_PROGRESS))
        assertFalse(slider.isFocusable)
        gesture(slider,x)
        assertEquals(count+1,ActionSink.ranges.size)
        click("p3-read-only","read-write")
        click("p3-disabled","disabled")
        assertFalse(slider.isEnabled)
        gesture(slider,x)
        assertEquals(count+1,ActionSink.ranges.size)
        click("p3-disabled","enabled")
        click("p3-accept","accept-mode")
        assertTrue(slider.requestFocusFromTouch())
        click("p3-set-slider","model80")
        assertEquals(16,slider.progress)
        assertSame(slider,leaf.findFocus())
    }

    @Test fun ratingKeepsNativeChoiceSeparateFromFocusAndRefusedRequests(){
        start(16,"rating")
        val stars=(1..5).map{widget("star-$it") as RadioButton}
        fun selected(index:Int){
            assertEquals(List(5){it==index-1},stars.map{it.isChecked})
            assertEquals(List(5){if(it<index)"★" else "☆"},stars.map{it.text.toString()})
        }
        selected(3)
        assertTrue(stars[2].requestFocusFromTouch())
        key(KeyEvent.KEYCODE_DPAD_RIGHT)
        assertEquals(listOf(true),ActionSink.checks)
        assertSame(stars[3],leaf.findFocus())
        selected(3)
        apply("four")
        selected(4)
        assertSame(stars[3],leaf.findFocus())
        val five=stars.last()
        gesture(five,five.width/2f,mouse=true)
        assertEquals(2,ActionSink.checks.size)
        apply("five")
        selected(5)
        click("p3-accept","refuse-mode")
        val before=ActionSink.checks.size
        gesture(stars[0],stars[0].width/2f)
        assertEquals(before+1,ActionSink.checks.size)
        selected(5)
        apply("refused")
        selected(5)
        click("p3-read-only","read-only")
        assertTrue(stars.none{it.isFocusable || it.isEnabled})
        gesture(stars[0],stars[0].width/2f)
        assertEquals(before+2,ActionSink.checks.size)
        click("p3-read-only","read-write")
        assertTrue(stars.all{it.isFocusable})
        click("p3-disabled","disabled")
        assertTrue(stars.none{it.isEnabled})
        selected(5)
    }

    @Test fun colorDrawsAlphaCheckerAndSeparatesDraftApplyCancelWithoutRemount(){
        start(15,"color-picker")
        val edit=widget("hex-edit") as EditText
        val preview=widget("rgba-preview")
        val alpha=widget("channel-3") as SeekBar
        val cancel=widget("cancel-color")
        fun colors(expected:Set<Int>){
            assertSame(preview,widget("rgba-preview"))
            assertTrue(preview.isShown && preview.width>0 && preview.height>0)
            val surface=Bitmap.createBitmap(preview.width,preview.height,Bitmap.Config.ARGB_8888)
            preview.draw(Canvas(surface))
            val pixels=IntArray(surface.width*surface.height)
            surface.getPixels(pixels,0,surface.width,0,0,surface.width,surface.height)
            assertEquals(expected,pixels.toSet())
        }
        assertTrue(edit.requestFocusFromTouch())
        type(edit,"#FF000080","translucent")
        assertSame(edit,leaf.findFocus())
        assertTrue(label("已应用：#245DE7FF").isShown)
        assertEquals(128,alpha.progress)
        colors(setOf(Color.rgb(204,76,76),Color.rgb(244,116,116)))
        gesture(alpha,0f,start=alpha.width/2f)
        assertEquals(0,ActionSink.ranges.last())
        assertEquals(128,alpha.progress)
        apply("transparent")
        assertEquals(0,alpha.progress)
        edit.value("#FF000000")
        colors(setOf(Color.rgb(152,152,152),Color.rgb(232,232,232)))
        click("apply-color","applied")
        assertTrue(label("已应用：#FF000000").isShown)
        assertTrue(edit.requestFocusFromTouch())
        type(edit,"#GG5588","invalid")
        assertNotNull(edit.error)
        assertFalse(widget("apply-color").isEnabled)
        assertTrue(cancel.requestFocusFromTouch())
        click("cancel-color","cancel")
        assertSame(cancel,leaf.findFocus())
        assertSame(edit,widget("hex-edit"))
        edit.value("#FF000000")
        assertNull(edit.error)
        assertTrue(edit.requestFocusFromTouch())
        type(edit,"#00FF00","green")
        colors(setOf(Color.GREEN))
        click("p3-accept","refuse-mode")
        click("apply-color","refused")
        assertTrue(label("已应用：#FF000000").isShown)
        assertSame(edit,leaf.findFocus())
        edit.value("#00FF00")
        click("cancel-color","reset")
        edit.value("#FF000000")
        colors(setOf(Color.rgb(152,152,152),Color.rgb(232,232,232)))
        val connection=checkNotNull(edit.onCreateInputConnection(EditorInfo()))
        click("p3-disabled","disabled")
        assertFalse(edit.isEnabled)
        assertFalse(alpha.isEnabled)
        assertFalse(widget("apply-color").isEnabled)
        assertFalse(cancel.isEnabled)
        assertNull(edit.onCreateInputConnection(EditorInfo()))
        assertFalse(connection.commitText("#123456",1))
        click("p3-disabled","enabled")
        assertTrue(edit.isEnabled && alpha.isEnabled)
        assertFalse(connection.commitText("#123456",1))
        edit.value("#FF000000")
    }
}
