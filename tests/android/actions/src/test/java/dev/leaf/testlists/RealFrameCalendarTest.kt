package dev.leaf.testlists

import android.graphics.Rect
import android.os.Looper
import android.os.SystemClock
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.inputmethod.EditorInfo
import android.widget.Button
import android.widget.EditText
import android.widget.TextView
import dev.leaf.runtime.LeafView
import dev.leaf.runtime.LeafActivity
import org.robolectric.shadows.ShadowDialog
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
@Config(sdk=[34],qualifiers="w360dp-h700dp-mdpi",shadows=[ActionSink::class],instrumentedPackages=["dev.leaf.runtime"])
class RealFrameCalendarTest {
    private lateinit var controller:ActivityController<BackTestActivity>
    private lateinit var dir:File
    private val leaf:LeafView get()=controller.get().leaf()
    @After fun clean(){
        if(::controller.isInitialized){leaf.disposeNative();controller.stop().destroy()}
    }
    private fun View.all():List<View> = listOf(this)+if(this is ViewGroup)
        (0 until childCount).flatMap{getChildAt(it).all()} else emptyList()
    private fun node(key:String)=leaf.all().singleOrNull{
        it.tag?.toString()?.endsWith("/k:${key.toByteArray().size}:$key")==true
    }
    private fun widget(key:String)=checkNotNull(node(key))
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
        dir=File(checkNotNull(System.getenv("LEAF_CALENDAR_FRAMES")),"$abi-$demo")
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

    private fun tap(target:View?=null) {
        val r=if(target==null)Rect(349,599,351,601) else Rect(0,0,target.width,target.height).also{
            leaf.offsetDescendantRectToMyCoords(target,it)
        }
        val now=SystemClock.uptimeMillis()
        for((i,kind) in listOf(MotionEvent.ACTION_DOWN,MotionEvent.ACTION_UP).withIndex()){
            val event=MotionEvent.obtain(now,now+i,kind,r.exactCenterX(),r.exactCenterY(),0)
            try{leaf.dispatchTouchEvent(event)}finally{event.recycle()}
        }
        shadowOf(Looper.getMainLooper()).idle()
    }
    private fun date(day:Int)=widget("day-$day") as Button
    private fun assertFocusDate(value:String)=assertEquals(value,leaf.findFocus()?.contentDescription?.toString())

    @Test fun standaloneCalendarUsesNativeNamedDaysAndSkipsTheBlockedOne(){
        start(15,"calendar")
        assertNotNull(node("p3-calendar"))
        assertNull(node("date-trigger"))
        val day22=date(22)
        val day23=date(23)
        val count=ActionSink.clicks.size
        assertTrue(day22.createAccessibilityNodeInfo().isSelected)
        val disabled=day23.createAccessibilityNodeInfo()
        assertEquals("2026-11-23",disabled.contentDescription)
        assertFalse(disabled.isEnabled)
        tap(day23)
        assertEquals(count,ActionSink.clicks.size)
        assertTrue(day22.requestFocusFromTouch())
        key(KeyEvent.KEYCODE_DPAD_RIGHT)
        assertEquals(listOf(7),ActionSink.calendarKeys)
        assertFocusDate("2026-11-22")
        apply("skip")
        assertFocusDate("2026-11-24")
        assertTrue(day22.isSelected)
        assertFalse(date(24).isSelected)
        click("p3-accept","refuse-mode")
        tap(date(24))
        assertEquals(count+1,ActionSink.clicks.size)
        apply("refused")
        assertTrue(day22.isSelected)
        click("p3-accept","accept-mode")
        tap(date(24))
        apply("selected")
        assertTrue(date(24).isSelected)
        assertTrue(label("选中日期：2026-11-24").isShown)
        click("next-month","next-month")
        assertEquals("2026-12-24",date(24).contentDescription)
        assertFalse(date(24).isSelected)
        click("prev-month","prev-month")
        assertEquals("2026-11-24",date(24).contentDescription)
        assertTrue(date(24).isSelected)
        click("clear-date","clear")
        assertTrue(label("未选日期").isShown)
        assertFalse(date(24).isSelected)
        click("directory-back","left")
        assertNull(node("p3-calendar"))
    }

    @Test fun datePickerKeepsFailedDraftsAndUsesAnAnchoredNonModalCalendar(){
        start(16,"date-picker")
        val edit=widget("date-edit") as EditText
        val trigger=widget("date-trigger") as Button
        fun done(name:String) {
            val before=ActionSink.structuredKeys.size
            assertTrue(checkNotNull(edit.onCreateInputConnection(EditorInfo()))
                .performEditorAction(EditorInfo.IME_ACTION_DONE))
            assertEquals(before+1,ActionSink.structuredKeys.size)
            apply(name)
        }
        assertNull(node("date-calendar"))
        assertTrue(edit.requestFocusFromTouch())
        type(edit,"2026-02-31","invalid")
        assertNotNull(edit.error)
        done("invalid-enter")
        edit.value("2026-02-31")
        assertTrue(label("选中日期：2026-11-22").isShown)
        type(edit,"2026-11-23","blocked")
        assertNotNull(edit.error)
        done("blocked-enter")
        assertTrue(label("选中日期：2026-11-22").isShown)
        type(edit,"2026-11-25","valid")
        assertNull(edit.error)
        done("direct")
        assertTrue(label("选中日期：2026-11-25").isShown)
        assertSame(edit,leaf.findFocus())

        click("p3-accept","refuse-mode")
        tap(trigger)
        assertEquals(listOf(0),ActionSink.popovers.map{it.cause})
        apply("open-refuse")
        assertFalse(ShadowDialog.getLatestDialog()?.isShowing==true)
        val embedded=widget("date-calendar")
        val panel=generateSequence<View>(embedded){it.parent as? View}.first{it is LeafView}
        val anchor=Rect(0,0,trigger.width,trigger.height)
        leaf.offsetDescendantRectToMyCoords(trigger,anchor)
        assertEquals(326,panel.width)
        assertEquals(anchor.bottom+4,panel.top)
        assertTrue(panel.left>=16 && panel.right<=344 && panel.bottom<=684)
        assertTrue(panel.elevation>0)
        assertFocusDate("2026-11-25")
        assertFalse(date(23).isEnabled)
        val oldDay=date(24)
        tap(oldDay)
        apply("refused")
        assertSame(embedded,widget("date-calendar"))
        assertSame(edit,widget("date-edit"))
        edit.value("2026-11-25")
        tap()
        assertEquals(2,ActionSink.popovers.last().cause)
        apply("outside")
        assertNull(node("date-calendar"))
        assertSame(trigger,leaf.findFocus())
        val n=ActionSink.clicks.size
        oldDay.performClick()
        assertEquals(n,ActionSink.clicks.size)

        click("p3-accept","accept-mode")
        tap(trigger)
        apply("open")
        assertFocusDate("2026-11-25")
        key(KeyEvent.KEYCODE_DPAD_LEFT)
        assertEquals(6,ActionSink.calendarKeys.last())
        apply("embedded-key")
        assertFocusDate("2026-11-24")
        tap(date(24))
        apply("selected")
        assertNull(node("date-calendar"))
        assertTrue(label("选中日期：2026-11-24").isShown)
        edit.value("2026-11-24")
        assertSame(trigger,leaf.findFocus())

        val activity=controller.get()
        val owner=LeafActivity::class.java
        owner.getDeclaredField("resumed").apply {isAccessible=true}.setBoolean(activity,true)
        tap(trigger)
        apply("reopen")
        val target=checkNotNull(leaf.popoverBackTarget())
        val dismissals=ActionSink.popovers.size
        leaf.imeVisibleForPopover={true}
        key(KeyEvent.KEYCODE_ESCAPE)
        assertFalse(leaf.dismissPopoverFromBack(target))
        assertEquals(dismissals,ActionSink.popovers.size)
        assertNotNull(node("date-calendar"))
        leaf.imeVisibleForPopover={false}
        val generation=owner.getDeclaredField("activeRegistration").apply{isAccessible=true}.getLong(activity)
        assertTrue(generation>0)
        owner.getDeclaredMethod("beginBackGesture",Long::class.javaPrimitiveType).apply{isAccessible=true}
            .invoke(activity,generation)
        owner.getDeclaredMethod("invokeBackGesture",Long::class.javaPrimitiveType,Boolean::class.javaPrimitiveType)
            .apply{isAccessible=true}.invoke(activity,generation,false)
        assertEquals(6,ActionSink.popovers.last().cause)
        assertTrue(ActionSink.backPhases.isEmpty())
        apply("back")
        assertNull(node("date-calendar"))
        assertSame(trigger,leaf.findFocus())
    }
}
