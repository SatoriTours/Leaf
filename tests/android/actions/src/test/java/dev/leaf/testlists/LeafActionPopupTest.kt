package dev.leaf.testlists

import android.app.Activity
import android.graphics.Rect
import android.os.SystemClock
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.widget.Button
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.ListView
import android.widget.PopupWindow
import android.widget.TextView
import dev.leaf.runtime.ActionCommand
import dev.leaf.runtime.LeafActionPopup
import dev.leaf.runtime.actionMenuPlacement
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.android.controller.ActivityController
import org.robolectric.annotation.Config

// Host-JVM drive of the native action popup: a real Activity, a real Button
// anchor, and the real PopupWindow/ListView with Android's own key, touch and
// attach-state dispatch. No LAV frames, no JNI owner, no device, no second
// runner; later action menus reuse this entry.
@RunWith(RobolectricTestRunner::class)
@Config(sdk=[34],qualifiers="mdpi")
class LeafActionPopupTest {
    private lateinit var controller:ActivityController<Activity>
    private lateinit var activity:Activity
    private lateinit var shell:FrameLayout
    private lateinit var trigger:Button
    private val picked=mutableListOf<String>()

    @Before fun setUp() {
        controller=Robolectric.buildActivity(Activity::class.java).setup()
        activity=controller.get()
        shell=FrameLayout(activity)
        trigger=Button(activity).apply {text="操作";id=View.generateViewId()}
        shell.addView(trigger,FrameLayout.LayoutParams(120,48))
        activity.setContentView(shell)
        layout()
        picked.clear()
    }
    @After fun tearDown() {controller.pause().stop().destroy()}

    // The decor is the trigger's root: it defines the window bounds the popup
    // is placed against, exactly as a real activity window does.
    private fun layout(width:Int=360,height:Int=640) {
        val exact={size:Int->View.MeasureSpec.makeMeasureSpec(size,View.MeasureSpec.EXACTLY)}
        val decor=activity.window.decorView
        decor.measure(exact(width),exact(height))
        decor.layout(0,0,width,height)
    }
    private fun openOn(anchor:View,vararg spec:Triple<String,String,Boolean>):LeafActionPopup =
        requireNotNull(LeafActionPopup.open(anchor,spec.map {ActionCommand(it.first,it.second,it.third)}) {
            picked+=it
        }) {"action popup did not open"}
    private fun open(vararg spec:Triple<String,String,Boolean>)=openOn(trigger,*spec)
    private fun window():PopupWindow =
        requireNotNull(shadowOf(RuntimeEnvironment.getApplication()).latestPopupWindow) {"no popup window"}
    private fun rows(popup:PopupWindow)=popup.contentView as ListView
    // Real WindowManager layout params of the popup decor: the closest the host
    // JVM gets to the placement the system window manager would apply.
    private fun windowParams():WindowManager.LayoutParams {
        val decor=requireNotNull(window().contentView.parent?.parent as? View) {"no popup decor"}
        return requireNotNull(decor.layoutParams as? WindowManager.LayoutParams) {"no window params"}
    }
    private fun key(view:View,code:Int) {
        view.dispatchKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN,code))
        view.dispatchKeyEvent(KeyEvent(KeyEvent.ACTION_UP,code))
    }
    // The popup window's own decor receives an outside touch, not the list.
    private fun outside(window:PopupWindow) {
        val decor=requireNotNull(window.contentView.parent?.parent as? View) {
            "popup content is not inside a popup decor"
        }
        val event=MotionEvent.obtain(SystemClock.uptimeMillis(),SystemClock.uptimeMillis(),
            MotionEvent.ACTION_OUTSIDE,-1f,-1f,0)
        try {decor.dispatchTouchEvent(event)} finally {event.recycle()}
    }

    @Test fun opensWithStableIdsLabelsAndDisabledRow() {
        val popup=open(Triple("rename","重命名",false),Triple("delete","删除",true),
            Triple("share","分享",false))
        assertTrue(popup.isShowing)
        val list=rows(window())
        assertEquals(3,list.adapter.count)
        assertFalse(list.adapter.areAllItemsEnabled())
        assertTrue(list.adapter.isEnabled(0))
        assertFalse(list.adapter.isEnabled(1))
        assertEquals("delete",(list.adapter.getItem(1) as ActionCommand).id)
        val disabled=list.adapter.getView(1,null,list) as TextView
        assertFalse(disabled.isEnabled)
        assertEquals("delete",disabled.tag)
        assertEquals("删除",disabled.text.toString())
        assertTrue(list.hasFocus())
        popup.teardown()
        assertFalse(popup.isShowing)
    }

    @Test fun disabledRowNeverEmitsAndEnabledCommitsOnce() {
        val popup=open(Triple("rename","重命名",false),Triple("delete","删除",true))
        val list=rows(window())
        list.performItemClick(list.adapter.getView(1,null,list),1,list.adapter.getItemId(1))
        assertTrue(picked.isEmpty())
        assertTrue(popup.isShowing)
        list.performItemClick(list.adapter.getView(0,null,list),0,list.adapter.getItemId(0))
        assertEquals(listOf("rename"),picked)
        assertFalse(popup.isShowing)
        list.performItemClick(list.adapter.getView(0,null,list),0,list.adapter.getItemId(0))
        assertEquals(listOf("rename"),picked)
    }

    @Test fun keyboardSkipsDisabledAndSelectsExactlyOnce() {
        val popup=open(Triple("rename","重命名",false),Triple("delete","删除",true),
            Triple("share","分享",false))
        val list=rows(window())
        key(list,KeyEvent.KEYCODE_DPAD_DOWN)
        key(list,KeyEvent.KEYCODE_ENTER)
        assertEquals(listOf("share"),picked)
        assertFalse(popup.isShowing)
        key(list,KeyEvent.KEYCODE_ENTER)
        assertEquals(1,picked.size)
    }

    @Test fun escapeAndBackCloseWithoutAction() {
        var popup=open(Triple("rename","重命名",false))
        key(rows(window()),KeyEvent.KEYCODE_ESCAPE)
        assertFalse(popup.isShowing)
        assertTrue(picked.isEmpty())

        popup=open(Triple("rename","重命名",false))
        key(rows(window()),KeyEvent.KEYCODE_BACK)
        assertFalse(popup.isShowing)
        assertTrue(picked.isEmpty())
    }

    @Test fun outsideTouchClosesWithoutAction() {
        val popup=open(Triple("rename","重命名",false),Triple("share","分享",false))
        outside(window())
        assertFalse(popup.isShowing)
        assertTrue(picked.isEmpty())
    }

    @Test fun anchorDetachClosesAndDropsStaleRows() {
        val popup=open(Triple("rename","重命名",false),Triple("delete","删除",false))
        val list=rows(window())
        shell.removeView(trigger)
        assertFalse(popup.isShowing)
        list.performItemClick(list.adapter.getView(0,null,list),0,list.adapter.getItemId(0))
        assertTrue(picked.isEmpty())
        popup.teardown()
        assertFalse(popup.isShowing)
    }

    @Test fun explicitTeardownKeepsOtherPageFocusAndReopenWorks() {
        val editor=EditText(activity).apply {setText("note")}
        shell.addView(editor,FrameLayout.LayoutParams(120,48).apply {topMargin=64})
        layout()
        assertTrue(editor.requestFocus())
        assertTrue(editor.hasFocus())

        var popup=open(Triple("rename","重命名",false))
        assertTrue(popup.isShowing)
        assertTrue(editor.hasFocus())
        val stale=rows(window())
        popup.teardown()
        assertFalse(popup.isShowing)
        assertTrue(editor.hasFocus())
        stale.performItemClick(stale.adapter.getView(0,null,stale),0,stale.adapter.getItemId(0))
        assertTrue(picked.isEmpty())

        popup=open(Triple("share","分享",false))
        assertTrue(popup.isShowing)
        key(rows(window()),KeyEvent.KEYCODE_ENTER)
        assertEquals(listOf("share"),picked)
    }

    @Test fun reopeningSameTriggerRetiresPreviousList() {
        val first=open(Triple("rename","重命名",false),Triple("delete","删除",false))
        val stale=rows(window())
        val second=open(Triple("rename","重命名",false),Triple("delete","删除",false))
        assertFalse(first.isShowing)
        assertTrue(second.isShowing)
        stale.performItemClick(stale.adapter.getView(0,null,stale),0,stale.adapter.getItemId(0))
        assertTrue(picked.isEmpty())
        key(rows(window()),KeyEvent.KEYCODE_ENTER)
        assertEquals(listOf("rename"),picked)
    }

    // The caller's List is only a read-only interface, not immutability: the
    // popup owns a snapshot, so mutating that list after open cannot change the
    // displayed rows, their order, their disabled state or the committed id.
    @Test fun ownedSnapshotIgnoresCallerMutations() {
        val source=mutableListOf(ActionCommand("rename","重命名"),ActionCommand("delete","删除",true))
        val popup=requireNotNull(LeafActionPopup.open(trigger,source) {picked+=it})
        val list=rows(window())
        source[0]=ActionCommand("other","其他")
        source[1]=ActionCommand("delete","删除",false)
        source.clear()
        assertEquals(2,list.adapter.count)
        assertEquals("rename",(list.adapter.getItem(0) as ActionCommand).id)
        assertEquals("delete",(list.adapter.getItem(1) as ActionCommand).id)
        assertFalse(list.adapter.isEnabled(1))
        list.performItemClick(list.adapter.getView(1,null,list),1,list.adapter.getItemId(1))
        assertTrue(picked.isEmpty())
        key(list,KeyEvent.KEYCODE_ENTER)
        assertEquals(listOf("rename"),picked)
        assertFalse(popup.isShowing)
    }

    // The per-trigger registry holds weak values, so no GC is needed for
    // correctness: close and detach remove their entry, and a reattached
    // trigger opens a fresh list instead of reusing a retired one.
    @Test fun reopenAfterCloseAndReattachKeepsSingleOwner() {
        var popup=open(Triple("a","A",false))
        outside(window())
        assertFalse(popup.isShowing)

        popup=open(Triple("b","B",false))
        assertTrue(popup.isShowing)
        key(rows(window()),KeyEvent.KEYCODE_ENTER)
        assertEquals(listOf("b"),picked)

        popup=open(Triple("c","C",false))
        shell.removeView(trigger)
        assertFalse(popup.isShowing)
        shell.addView(trigger,FrameLayout.LayoutParams(120,48))
        layout()
        popup=open(Triple("d","D",false))
        assertTrue(popup.isShowing)
        key(rows(window()),KeyEvent.KEYCODE_ENTER)
        assertEquals(listOf("b","d"),picked)
    }

    // Placement math is asserted directly: window coordinates, flip, clamping
    // and the 8-row cap. Bounds carry their own origin so an inset window stays
    // consistent; this is a computation assertion, not device placement.
    @Test fun placementFlipsClampsAndStaysInsideBounds() {
        val bounds=Rect(0,0,360,640)
        assertEquals(Rect(40,348,216,492),
            actionMenuPlacement(Rect(40,300,200,348),bounds,176,48,3,false))
        assertEquals(Rect(40,416,216,560),
            actionMenuPlacement(Rect(40,560,200,608),bounds,176,48,3,false))
        assertEquals(Rect(0,48,176,432),
            actionMenuPlacement(Rect(0,0,120,48),bounds,176,48,20,false))
        assertEquals(Rect(24,0,200,100),
            actionMenuPlacement(Rect(120,100,240,148),Rect(0,0,200,240),176,48,3,false))
        val inset=actionMenuPlacement(Rect(140,130,260,178),Rect(20,30,220,270),176,48,3,false)
        assertEquals(Rect(44,30,220,130),inset)
        assertTrue(Rect(20,30,220,270).contains(inset))
        assertTrue(actionMenuPlacement(Rect(),bounds,176,48,3,false).isEmpty)
        assertTrue(actionMenuPlacement(Rect(0,0,120,48),Rect(),176,48,3,false).isEmpty)
    }

    @Test fun placementHonorsRtlNarrowAndShortWindows() {
        val bounds=Rect(0,0,360,640)
        assertEquals(Rect(100,348,276,444),
            actionMenuPlacement(Rect(100,300,260,348),bounds,176,48,2,false))
        assertEquals(Rect(84,348,260,444),
            actionMenuPlacement(Rect(100,300,260,348),bounds,176,48,2,true))
        val narrow=actionMenuPlacement(Rect(150,100,270,148),Rect(0,0,220,240),176,48,2,false)
        assertEquals(Rect(44,4,220,100),narrow)
        val short=actionMenuPlacement(Rect(40,60,160,108),Rect(0,0,360,120),176,48,2,false)
        assertEquals(Rect(40,0,216,60),short)
    }

    // The real popup decor's WindowManager params are produced from the
    // trigger's window coordinates (getLocationInWindow), not screen
    // coordinates, and RTL aligns the menu's end edge to the trigger's. Actual
    // window-manager placement still needs a device (the SDK34 host has no
    // status-bar offset, so window and screen coordinates coincide here).
    @Test fun realPopupUsesWindowCoordinatesAndRtl() {
        trigger.layoutParams=FrameLayout.LayoutParams(120,48).apply {leftMargin=160;topMargin=100}
        layout()
        var popup=open(Triple("a","A",false),Triple("b","B",false))
        assertTrue(popup.isShowing)
        var params=windowParams()
        assertEquals(160,params.x)
        assertEquals(148,params.y)
        assertEquals(176,params.width)
        assertEquals(96,params.height)
        popup.teardown()

        // getLayoutDirection() is the direction source the popup reads; the host
        // JVM does not run a real traversal that would resolve setLayoutDirection,
        // so a trigger with an explicit RTL direction drives the same code path.
        shell.removeView(trigger)
        val rtl=object:Button(activity) {
            override fun getLayoutDirection()=View.LAYOUT_DIRECTION_RTL
        }.apply {text="操作"}
        assertEquals(View.LAYOUT_DIRECTION_RTL,rtl.layoutDirection)
        shell.addView(rtl,FrameLayout.LayoutParams(120,48).apply {leftMargin=160;topMargin=100})
        layout()
        popup=openOn(rtl,Triple("a","A",false),Triple("b","B",false))
        params=windowParams()
        assertEquals(280-176,params.x)
        assertEquals(148,params.y)
        popup.teardown()
    }

    @Test fun realPopupClampsToNarrowAndShortWindows() {
        trigger.layoutParams=FrameLayout.LayoutParams(120,48).apply {leftMargin=120;topMargin=100}
        layout(200,240)
        var popup=open(Triple("a","A",false),Triple("b","B",false))
        var params=windowParams()
        assertEquals(176,params.width)
        assertEquals(24,params.x)
        assertEquals(4,params.y)
        assertEquals(96,params.height)
        popup.teardown()

        trigger.layoutParams=FrameLayout.LayoutParams(120,48).apply {leftMargin=40;topMargin=60}
        layout(360,120)
        popup=open(Triple("a","A",false),Triple("b","B",false))
        params=windowParams()
        assertEquals(40,params.x)
        assertEquals(0,params.y)
        assertEquals(176,params.width)
        assertEquals(60,params.height)
        popup.teardown()
    }

    @Test fun invalidContractsAreRefused() {
        assertNull(shadowOf(RuntimeEnvironment.getApplication()).latestPopupWindow)
        assertNull(LeafActionPopup.open(trigger,emptyList()) {picked+=it})
        assertNull(LeafActionPopup.open(trigger,listOf(ActionCommand("a","A"),ActionCommand("a","B"))) {
            picked+=it
        })
        assertNull(LeafActionPopup.open(trigger,listOf(ActionCommand("","A"))) {picked+=it})
        assertNull(LeafActionPopup.open(trigger,listOf(ActionCommand("a",""))) {picked+=it})
        assertNull(LeafActionPopup.open(trigger,listOf(ActionCommand("a","A",true))) {picked+=it})
        assertNull(LeafActionPopup.open(Button(activity),listOf(ActionCommand("a","A"))) {picked+=it})

        val ceiling=(1..64).map {ActionCommand("id$it","命令$it")}
        val full=requireNotNull(LeafActionPopup.open(trigger,ceiling) {picked+=it})
        assertEquals(64,rows(window()).adapter.count)
        full.teardown()
        assertNull(LeafActionPopup.open(trigger,ceiling+ActionCommand("id65","命令65")) {picked+=it})

        // The shared actionReason rule owns UTF-8 byte bounds, whitespace and
        // NUL; the frame parse must enforce it before this widget. The widget
        // deliberately has no second, differently spaced-in rule.
        val spaced=requireNotNull(LeafActionPopup.open(trigger,listOf(ActionCommand("a","重 命名"))) {
            picked+=it
        })
        assertEquals("重 命名",(rows(window()).adapter.getItem(0) as ActionCommand).label)
        spaced.teardown()
        assertFalse(window().isShowing)
        assertTrue(picked.isEmpty())
    }
}
