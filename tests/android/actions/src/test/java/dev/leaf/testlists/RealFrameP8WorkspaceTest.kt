package dev.leaf.testlists

import android.graphics.Rect
import android.os.Looper
import android.os.SystemClock
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.inputmethod.EditorInfo
import android.widget.EditText
import android.widget.ListView
import dev.leaf.runtime.LeafView
import java.io.File
import org.junit.After
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.android.controller.ActivityController
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk=[34],qualifiers="w360dp-h700dp-mdpi",shadows=[ActionSink::class],instrumentedPackages=["dev.leaf.runtime"])
class RealFrameP8WorkspaceTest {
    private lateinit var controller:ActivityController<BackTestActivity>
    private lateinit var dir:File
    private val leaf:LeafView get()=controller.get().leaf()
    private val board get()=widget("workspace-board")
    private val input get()=widget("workspace-edit") as EditText
    @After fun clean(){
        if(::controller.isInitialized){leaf.disposeNative();controller.stop().destroy()}
    }
    private fun View.all():List<View> = listOf(this)+if(this is ViewGroup)
        (0 until childCount).flatMap{getChildAt(it).all()} else emptyList()
    private fun widget(key:String)=leaf.all().single{
        it.tag?.toString()?.endsWith("/k:${key.toByteArray().size}:$key")==true
    }
    private fun frame(name:String,i:Int=0)=File(dir,"$name-$i.lav").readBytes()
    private fun bounds(v:View)=Rect(v.left,v.top,v.right,v.bottom)
    private fun apply(name:String,width:Int=360){
        repeat(File(dir,"$name.count").readText().toInt()){i->
            leaf.stageNative(frame(name,i));leaf.applyNative()
        }
        val decor=controller.get().window.decorView
        decor.measure(View.MeasureSpec.makeMeasureSpec(width,View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(700,View.MeasureSpec.EXACTLY))
        decor.layout(0,0,width,700)
        shadowOf(Looper.getMainLooper()).idle()
    }
    private fun start(abi:Int,demo:String){
        dir=File(checkNotNull(System.getenv("LEAF_P8_WORKSPACE_FRAMES")),"$abi-$demo")
        controller=Robolectric.buildActivity(BackTestActivity::class.java)
            .create().start().postCreate(null).visible()
        controller.get().mountNow()
        controller.windowFocusChanged(true)
        leaf.bindNative(frame("directory"))
        leaf.editorsActiveNative(true)
        ActionSink.reset()
        for(name in File(dir,"directory-batches.txt").readLines())apply(name)
    }
    private fun key(code:Int){
        val now=SystemClock.uptimeMillis()
        leaf.dispatchKeyEvent(KeyEvent(now,now,KeyEvent.ACTION_DOWN,code,0))
        leaf.dispatchKeyEvent(KeyEvent(now,now+1,KeyEvent.ACTION_UP,code,0))
        shadowOf(Looper.getMainLooper()).idle()
    }
    private fun motion(action:Int,x:Float,y:Float){
        val now=SystemClock.uptimeMillis()
        val event=MotionEvent.obtain(now,now,action,x,y,0)
        try {board.dispatchTouchEvent(event)} finally{event.recycle()}
    }
    private fun drag(from:View,x:Float,y:Float,end:Int=MotionEvent.ACTION_UP){
        motion(MotionEvent.ACTION_DOWN,from.x+from.width/2f,from.y+from.height/2f)
        motion(MotionEvent.ACTION_MOVE,x,y)
        motion(end,x,y)
    }
    private fun typeDraft(){
        assertTrue(input.requestFocus())
        input.setText("保留的工作区草稿")
        assertEquals("保留的工作区草稿",ActionSink.inputs.last().value)
        apply("typed")
    }

    @Test fun dockKeepsAcceptedControlsAcrossBadCandidateRefusalAndHiddenTab(){
        start(15,"dock")
        typeDraft()
        val edit=input
        val source=widget("workspace-rich") as ViewGroup
        val notes=widget("panel-notes")
        apply("roomy",560)
        val divider=widget("divider-0")
        val left=divider.left
        assertTrue(divider.requestFocusFromTouch())
        key(KeyEvent.KEYCODE_DPAD_RIGHT)
        assertEquals(2,ActionSink.workspaceFacts.last().action)
        assertEquals(left,divider.left)
        apply("keyboard-split",560)
        assertTrue(divider.left>left)
        apply("compact")
        assertTrue(edit.requestFocusFromTouch())
        val bounds=bounds(notes)
        edit.setSelection(2,5)
        val stale=checkNotNull(edit.onCreateInputConnection(EditorInfo()))
        // First prove that this exact next owner frame can stage. Then corrupt
        // one panel id without changing framing and exercise native discard.
        val good=frame("hidden")
        leaf.stageNative(good)
        leaf.discardNative()
        val marker="notes".toByteArray()
        val at=(4..good.size-marker.size).first { i->
            good[i-4]==5.toByte() && good[i-3]==0.toByte() && good[i-2]==0.toByte() && good[i-1]==0.toByte() &&
                marker.indices.all{good[i+it]==marker[it]}
        }
        val bad=good.copyOf().also{it[at]='x'.code.toByte()}
        assertThrows(IllegalStateException::class.java){leaf.stageNative(bad)}
        leaf.discardNative()
        assertSame(edit,input)
        assertSame(source,widget("workspace-rich"))
        assertSame(edit,leaf.findFocus())
        assertEquals(2,edit.selectionStart)
        assertEquals(5,edit.selectionEnd)
        assertEquals("保留的工作区草稿",edit.text.toString())
        assertEquals(bounds,bounds(notes))
        assertTrue(notes.isShown)
        widget("tab-guide").performClick()
        apply("hidden")
        assertFalse(notes.isShown)
        assertFalse(edit.isShown)
        assertFalse(edit.requestFocus())
        assertNull(edit.onCreateInputConnection(EditorInfo()))
        assertFalse(stale.commitText("隐藏写入",1))
        widget("tab-notes").performClick()
        apply("shown")
        assertSame(edit,input)
        assertEquals("保留的工作区草稿",edit.text.toString())
        assertFalse(stale.commitText("重放",1))
        widget("workspace-reject").performClick()
        apply("reject")
        assertTrue(edit.requestFocusFromTouch())
        edit.setSelection(1,4)
        val original=bounds(notes)
        val before=ActionSink.workspaceFacts.size
        drag(widget("tab-notes"),285f,155f,MotionEvent.ACTION_CANCEL)
        assertEquals(before,ActionSink.workspaceFacts.size)
        drag(widget("tab-notes"),285f,155f)
        assertEquals(before+1,ActionSink.workspaceFacts.size)
        assertEquals(original,bounds(notes))
        apply("refused")
        assertEquals(original,bounds(notes))
        assertSame(edit,input)
        assertSame(edit,leaf.findFocus())
        assertEquals(1,edit.selectionStart)
        assertEquals(4,edit.selectionEnd)
        widget("workspace-reject").performClick()
        apply("allow")
        drag(widget("tab-notes"),285f,155f)
        apply("docked")
        assertNotEquals(original,bounds(notes))
        assertSame(edit,input)
        assertSame(source,widget("workspace-rich"))
        assertEquals("保留的工作区草稿",edit.text.toString())
    }

    @Test fun gridMovesAndResizesOnlyOnAcceptanceAndKeyboardMenuRemainsReachable(){
        start(16,"grid-layout")
        typeDraft()
        val edit=input
        val notes=widget("panel-notes")
        val grip=widget("tab-notes")
        val guide=widget("panel-guide")
        val baseline=bounds(notes)
        drag(grip,140f,155f)
        assertEquals(140.0,ActionSink.workspaceFacts.last().x,0.01)
        assertEquals(baseline,bounds(notes)) // owner's collision rejection emits no layout
        drag(grip,45f,250f)
        apply("moved")
        assertTrue(notes.top>baseline.top)
        assertSame(edit,input)
        drag(widget("tab-guide"),310f,180f)
        apply("guide-moved")
        val small=guide.height
        drag(widget("stretch-guide"),310f,250f)
        apply("stretched")
        assertTrue(guide.height>small)
        val menu=widget("commands-guide")
        assertTrue(menu.requestFocusFromTouch())
        key(KeyEvent.KEYCODE_ENTER)
        assertEquals(1,ActionSink.menus.size)
        leaf.menuNative(File(dir,"commands.lav").readBytes())
        val popup=shadowOf(RuntimeEnvironment.getApplication()).latestPopupWindow
        assertTrue(popup.isShowing)
        val rows=popup.contentView as ListView
        assertTrue(rows.adapter.isEnabled(4))
        assertFalse(rows.adapter.isEnabled(0))
        rows.performItemClick(rows.adapter.getView(4,null,rows),4,rows.adapter.getItemId(4))
        assertEquals("4",ActionSink.actions.single().id)
        apply("menu-shrink")
        assertEquals(small,guide.height)

        widget("workspace-lock").performClick()
        apply("locked")
        assertFalse(grip.isEnabled)
        assertFalse(widget("stretch-notes").isEnabled)
        assertFalse(widget("commands-notes").isEnabled)
        val count=ActionSink.workspaceFacts.size
        drag(grip,300f,125f)
        assertEquals(count,ActionSink.workspaceFacts.size)
        val wide=board.width
        apply("narrow",216)
        assertTrue(board.width<wide)
        for(piece in listOf(notes,guide,widget("panel-source"))){
            val visible=Rect()
            assertTrue(piece.getLocalVisibleRect(visible))
            assertTrue(piece.right<=board.width)
            assertTrue(piece.bottom<=board.height)
        }
        apply("wide")
        val root=board
        val guideGrip=widget("tab-guide")
        motion(MotionEvent.ACTION_DOWN,guideGrip.x+2,guideGrip.y+2)
        motion(MotionEvent.ACTION_MOVE,100f,120f)
        leaf.editorsActiveNative(false)
        leaf.editorsActiveNative(true)
        motion(MotionEvent.ACTION_UP,100f,120f)
        assertEquals(count,ActionSink.workspaceFacts.size)
        motion(MotionEvent.ACTION_DOWN,guideGrip.x+2,guideGrip.y+2)
        motion(MotionEvent.ACTION_MOVE,100f,120f)
        widget("directory-back").performClick()
        apply("left")
        assertFalse(root.isAttachedToWindow)
        assertEquals(count,ActionSink.workspaceFacts.size)
        apply("reopened")
        assertNotSame(root,board)
        assertNotSame(edit,input)
        assertEquals("保留的工作区草稿",input.text.toString())
    }
}
