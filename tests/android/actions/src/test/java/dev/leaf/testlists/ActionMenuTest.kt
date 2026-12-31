package dev.leaf.testlists

import android.app.Activity
import android.view.View
import android.widget.Button
import android.widget.ListView
import dev.leaf.runtime.ActionCommand
import dev.leaf.runtime.AndroidCall
import dev.leaf.runtime.AndroidViewsBridge
import dev.leaf.runtime.LeafRuntime
import dev.leaf.runtime.LeafView
import dev.leaf.runtime.NativeBridge
import java.nio.ByteBuffer
import java.nio.ByteOrder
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
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements

// Host-JVM drive of the private ABI15/16 frame: real LeafView, real Android
// Button, real PopupWindow/ListView; only outbound JNI facts are recorded.
// The frames are built by this test to the frozen wire layout because the
// offline Nim owner toolchain is unavailable in this environment.
data class MenuFact(val handle:Long,val sequence:Long,val revision:Long,val binding:Long)
data class ActionFact(val handle:Long,val sequence:Long,val revision:Long,val binding:Long,
    val generation:Long,val id:String)
data class ClickFact(val handle:Long,val sequence:Long,val revision:Long,val binding:Long,val kind:Int)
data class ToastFact(val handle:Long,val sequence:Long,val revision:Long,val binding:Long,
    val generation:Long,val reason:Int)

data class TextFact(val value:String,val phase:Int,val anchor:Int,val caret:Int,val binding:Long)
data class DismissFact(val handle:Long,val sequence:Long,val revision:Long,val mount:Long,val source:Int)

@Implements(value=AndroidViewsBridge::class,isInAndroidSdk=false)
class ActionSink {
    @Implementation fun loadRuntime(name:String){}
    @Implementation fun createOwnerWithResources(assets:android.content.res.AssetManager,
        dataDirectory:ByteArray,cacheDirectory:ByteArray)=AndroidCall().apply {owner=1}
    @Implementation fun attach(owner:Long,view:dev.leaf.runtime.LeafView,width:Double,
        height:Double,scale:Double)=AndroidCall().apply {mount=7}
    @Implementation fun phase(owner:Long,mount:Long,phase:Int):Boolean {
        phases+=phase
        if(phase==3){
            if(throwOnPhase)throw IllegalStateException("injected turn failure")
            return acceptTurn
        }
        if(phase==2)return acceptPause
        return true
    }
    @Implementation fun pending(owner:Long,mount:Long):Boolean=
        if(pendingQueue.isEmpty())pendingWork else pendingQueue.removeFirst()
    @Implementation fun resizeResult(owner:Long,mount:Long,w:Double,h:Double)=AndroidCall()
    @Implementation fun back(owner:Long,activityMount:Long,session:Long,eventMount:Long,
        handle:Long,sequence:Long,revision:Long,binding:Long,request:Long,router:Long,
        history:Long,current:Long,previous:Long,depth:Int,phase:Int):Boolean {
        backPhases+=phase;return true
    }
    @Implementation fun close(owner:Long){}
    @Implementation fun menu(owner:Long,activityMount:Long,session:Long,eventMount:Long,
        handle:Long,sequence:Long,revision:Long,binding:Long):Boolean {
        menus+=MenuFact(handle,sequence,revision,binding);return true
    }
    @Implementation fun action(owner:Long,activityMount:Long,session:Long,eventMount:Long,
        handle:Long,sequence:Long,revision:Long,binding:Long,generation:Long,id:ByteArray):Boolean {
        actions+=ActionFact(handle,sequence,revision,binding,generation,id.decodeToString());return true
    }
    @Implementation fun event(owner:Long,activityMount:Long,session:Long,eventMount:Long,
        handle:Long,sequence:Long,revision:Long,binding:Long,kind:Int):Boolean {
        clicks+=ClickFact(handle,sequence,revision,binding,kind);return true
    }
    @Implementation fun toast(owner:Long,activityMount:Long,session:Long,eventMount:Long,
        handle:Long,sequence:Long,revision:Long,binding:Long,generation:Long,reason:Int):Boolean {
        toasts+=ToastFact(handle,sequence,revision,binding,generation,reason);return true
    }
    @Implementation fun overlayDismiss(owner:Long,activityMount:Long,session:Long,eventMount:Long,
        handle:Long,sequence:Long,revision:Long,binding:Long,source:Int):Boolean {
        dismissals+=DismissFact(handle,sequence,revision,eventMount,source)
        return acceptDismiss
    }
    @Implementation fun input(owner:Long,activityMount:Long,session:Long,eventMount:Long,
        handle:Long,sequence:Long,revision:Long,binding:Long,kind:Int,value:ByteArray,phase:Int,
        anchor:Int,caret:Int):Boolean {
        inputs+=TextFact(value.decodeToString(),phase,anchor,caret,binding)
        if(kind==2)submissions+=value.decodeToString()
        return true
    }
    @Implementation fun popover(owner:Long,activityMount:Long,session:Long,eventMount:Long,
        handle:Long,sequence:Long,revision:Long,binding:Long,cause:Int):Boolean {
        popovers+=PopoverFact(handle,revision,eventMount,cause)
        return true
    }
    @Implementation fun checked(owner:Long,activityMount:Long,session:Long,eventMount:Long,
        handle:Long,sequence:Long,revision:Long,binding:Long,checked:Boolean):Boolean {
        checks+=checked
        return true
    }
    data class PopoverFact(val handle:Long,val revision:Long,val mount:Long,val cause:Int)
    @Implementation fun commandSubmit(owner:Long,activityMount:Long,session:Long,eventMount:Long,
        handle:Long,sequence:Long,revision:Long,binding:Long):Boolean {
        commands+=ClickFact(handle,sequence,revision,binding,2)
        return true
    }
    data class TabFact(val index:Int,val revision:Long,val binding:Long)
    @Implementation fun tab(owner:Long,activityMount:Long,session:Long,eventMount:Long,
        handle:Long,sequence:Long,revision:Long,binding:Long,index:Int):Boolean {
        tabs+=TabFact(index,revision,binding)
        return true
    }
    @Implementation fun split(owner:Long,activityMount:Long,session:Long,eventMount:Long,
        handle:Long,sequence:Long,revision:Long,binding:Long,ratio:Int):Boolean {
        splits+=ratio
        return true
    }
    data class DataFact(val action:Int,val index:Int,val revision:Long,val binding:Long)
    @Implementation fun data(owner:Long,activityMount:Long,session:Long,eventMount:Long,
        handle:Long,sequence:Long,revision:Long,binding:Long,action:Int,index:Int):Boolean {
        dataFacts+=DataFact(action,index,revision,binding)
        return true
    }
    @Implementation fun scroll(owner:Long,activityMount:Long,session:Long,eventMount:Long,
        handle:Long,sequence:Long,revision:Long,source:Long,offset:Double):Boolean {
        offsets+=offset
        return true
    }
    @Implementation fun protect(owner:Long,activityMount:Long,session:Long,eventMount:Long,
        handle:Long,sequence:Long,revision:Long,binding:Long,reasons:Int):Boolean=true
    @Implementation fun messageScroll(owner:Long,activityMount:Long,session:Long,eventMount:Long,
        handle:Long,sequence:Long,revision:Long,binding:Long,offset:Double):Int{
        messageOffsets+=offset
        return messageNativeCount
    }
    @Implementation fun messageUnread(owner:Long,activityMount:Long,session:Long,eventMount:Long,
        handle:Long,sequence:Long,revision:Long,binding:Long,count:Int):Boolean{
        messageCounts+=count
        return true
    }
    @Implementation fun messageHistory(owner:Long,activityMount:Long,session:Long,eventMount:Long,
        handle:Long,sequence:Long,revision:Long,binding:Long,generation:Long):Boolean{
        historyFacts+=generation
        return true
    }
    data class DocumentLinkFact(val first:Int,val last:Int,val revision:Long,val binding:Long)
    @Implementation fun documentLink(owner:Long,activityMount:Long,session:Long,eventMount:Long,
        handle:Long,sequence:Long,revision:Long,binding:Long,first:Int,last:Int):Boolean{
        documentLinks+=DocumentLinkFact(first,last,revision,binding)
        return true
    }
    data class DocumentEditFact(val value:String,val phase:Int,val only:Boolean,val anchor:Int,val caret:Int)
    @Implementation fun documentEdit(owner:Long,activityMount:Long,session:Long,eventMount:Long,
        handle:Long,sequence:Long,revision:Long,binding:Long,value:ByteArray,phase:Int,only:Boolean,
        anchor:Int,caret:Int):Boolean{
        documentEdits+=DocumentEditFact(value.decodeToString(),phase,only,anchor,caret)
        return true
    }
    data class CarouselFact(val root:Long,val source:Long,val action:Int,val revision:Long,val binding:Long)
    @Implementation fun carousel(owner:Long,activityMount:Long,session:Long,eventMount:Long,
        root:Long,source:Long,sequence:Long,revision:Long,binding:Long,action:Int):Boolean {
        carouselFacts+=CarouselFact(root,source,action,revision,binding)
        return true
    }
    data class WorkspaceFact(val root:Long,val source:Long,val revision:Long,val action:Int,val x:Double,val y:Double)
    @Implementation fun workspace(owner:Long,activityMount:Long,session:Long,eventMount:Long,
        root:Long,source:Long,sequence:Long,revision:Long,action:Int,x:Double,y:Double):Boolean {
        workspaceFacts+=WorkspaceFact(root,source,revision,action,x,y)
        return true
    }
    @Implementation fun structuredSubmit(owner:Long,activityMount:Long,session:Long,eventMount:Long,
        handle:Long,sequence:Long,revision:Long,binding:Long,code:Int):Boolean {
        structuredKeys+=code
        return true
    }
    @Implementation fun galleryRange(owner:Long,activityMount:Long,session:Long,eventMount:Long,
        handle:Long,sequence:Long,revision:Long,value:Int):Boolean {
        ranges+=value
        return true
    }
    @Implementation fun calendarKey(owner:Long,activityMount:Long,session:Long,eventMount:Long,
        handle:Long,sequence:Long,revision:Long,code:Int):Boolean {
        calendarKeys+=code
        return true
    }
    @Implementation fun selectChoice(owner:Long,activityMount:Long,session:Long,eventMount:Long,
        root:Long,sequence:Long,revision:Long,key:ByteArray):Boolean {
        selectChoices+=key.toString(Charsets.UTF_8)
        return true
    }
    companion object {
        val selectChoices=mutableListOf<String>()
        val calendarKeys=mutableListOf<Int>()
        val ranges=mutableListOf<Int>()
        val structuredKeys=mutableListOf<Int>()
        val workspaceFacts=mutableListOf<WorkspaceFact>()
        val carouselFacts=mutableListOf<CarouselFact>()
        val documentEdits=mutableListOf<DocumentEditFact>()
        val documentLinks=mutableListOf<DocumentLinkFact>()
        var messageNativeCount=0
        val messageOffsets=mutableListOf<Double>()
        val messageCounts=mutableListOf<Int>()
        val historyFacts=mutableListOf<Long>()
        val offsets=mutableListOf<Double>()
        val submissions=mutableListOf<String>()
        val dataFacts=mutableListOf<DataFact>()
        val splits=mutableListOf<Int>()
        val tabs=mutableListOf<TabFact>()
        val commands=mutableListOf<ClickFact>()
        val popovers=mutableListOf<PopoverFact>()
        val checks=mutableListOf<Boolean>()
        val inputs=mutableListOf<TextFact>()
        var acceptDismiss=false
        val dismissals=mutableListOf<DismissFact>()
        val menus=mutableListOf<MenuFact>()
        val actions=mutableListOf<ActionFact>()
        val clicks=mutableListOf<ClickFact>()
        val toasts=mutableListOf<ToastFact>()
        val backPhases=mutableListOf<Int>()
        val phases=mutableListOf<Int>()
        val pendingQueue=java.util.ArrayDeque<Boolean>()
        var pendingWork=false
        var acceptTurn=true
        var acceptPause=true
        var throwOnPhase=false
        fun reset(){menus.clear();actions.clear();clicks.clear();toasts.clear();backPhases.clear();phases.clear();pendingQueue.clear();dismissals.clear();inputs.clear();popovers.clear();checks.clear();commands.clear();tabs.clear();splits.clear();dataFacts.clear();offsets.clear();submissions.clear();messageOffsets.clear();messageCounts.clear();historyFacts.clear();documentLinks.clear();documentEdits.clear();carouselFacts.clear();workspaceFacts.clear();structuredKeys.clear();ranges.clear();calendarKeys.clear();selectChoices.clear();messageNativeCount=0;acceptDismiss=false;pendingWork=false;acceptTurn=true;acceptPause=true;throwOnPhase=false}
    }
}

@RunWith(RobolectricTestRunner::class)
@Config(sdk=[34],qualifiers="mdpi",shadows=[ActionSink::class],
    instrumentedPackages=["dev.leaf.runtime"])
class ActionMenuTest {
    private lateinit var controller:ActivityController<Activity>
    private lateinit var activity:Activity
    private lateinit var view:LeafView

    private val lav1=0x3156414c
    private val lavc=0x4356414c
    private val lavf=0x4656414c
    private val lavg=0x4756414c

    @After fun tearDown() {if(::view.isInitialized)view.disposeNative();if(::controller.isInitialized)controller.pause().stop().destroy()}

    private fun layoutWindow() {
        val exact={n:Int->View.MeasureSpec.makeMeasureSpec(n,View.MeasureSpec.EXACTLY)}
        val decor=activity.window.decorView
        decor.measure(exact(360),exact(640))
        decor.layout(0,0,360,640)
    }
    private fun open(magic:Int,revision:Long,role:Int,actions:List<ActionCommand>,primary:Boolean=false) {
        controller=Robolectric.buildActivity(Activity::class.java).setup()
        activity=controller.get()
        val runtime=LeafRuntime::class.java.getDeclaredConstructor(Long::class.javaPrimitiveType)
            .apply {isAccessible=true}.newInstance(1L)
        view=LeafView(activity,runtime)
        activity.setContentView(view)
        layoutWindow()
        view.bindNative(frame(magic,revision,role,actions,primary=primary))
        view.activityMount=1L
        ActionSink.reset()
        view.stageNative(frame(magic,revision,role,actions,primary=primary))
        view.applyNative()
        layoutWindow()
    }
    private class Wire {
        val b=ByteBuffer.allocate(8192).order(ByteOrder.LITTLE_ENDIAN)
        fun u32(v:Int){b.putInt(v)}
        fun u64(v:Long){b.putLong(v)}
        fun num(v:Double){b.putDouble(v)}
        fun str(v:String){val x=NativeBridge.encodeUtf8(v);b.putInt(x.size);b.put(x)}
        fun bytes()=b.array().copyOf(b.position())
    }
    private fun Wire.op(magic:Int,update:Boolean,handle:Long,parent:Long,index:Int,nodeKind:Int,
        enabled:Boolean,click:Boolean,id:String,label:String,role:Int,actions:List<ActionCommand>) {
        val editors=magic!=lav1
        val controls=magic!=lav1 && magic!=0x3256414c
        val lists=magic!=lav1 && magic!=0x3256414c && magic!=0x3356414c
        val navigation=lists && magic!=0x3456414c
        val weights=magic==0x3856414c || magic==0x4156414c || magic==lavc || magic==lavg
        val sizes=magic==0x3756414c || weights || magic==0x3956414c || magic==lavf || magic==lavg
        val gallery=magic==0x3956414c || magic==0x4156414c || magic==0x4256414c || magic==lavc ||
            magic==lavf || magic==lavg
        u32(if(update)1 else 0);u64(handle);u64(parent);u32(index);u32(nodeKind)
        u32(if(enabled)1 else 0);u32(if(click)1 else 0)
        str(id);str(label)
        if(editors){str("");str("")}
        if(controls){u32(0);num(0.0)}
        if(lists){u32(0);u32(0)}
        if(navigation){u32(0);u32(0)} // back / hasNavigation
        if(sizes && nodeKind in 2..4)num(0.0)
        if(weights && nodeKind in 2..4)u32(0)
        if(!gallery){ } else if(role==0)u32(0) else {
            u32(role);u32(0);u32(0);u32(0);u32(0);u32(0);u32(0) // role..glyph count
            if(role==30){
                u32(actions.size)
                for(item in actions){str(item.id);str(item.label);u32(if(item.disabled)1 else 0)}
            }
        }
    }
    private fun frame(magic:Int,revision:Long,role:Int,actions:List<ActionCommand>,
        update:Boolean=false,primary:Boolean=false):ByteArray {
        val w=Wire()
        w.u32(magic);w.u64(1);w.u64(1);w.u64(revision)
        w.u32(if(primary)3 else 2);w.u32(if(primary)3 else 2)
        w.op(magic,update,1,0,0,0,true,false,"root","",0,actions)
        w.op(magic,update,2,1,0,3,true,true,"menu","草稿操作",role,actions)
        if(primary){w.op(magic,update,3,1,1,3,true,true,"primary","保存草稿",3,actions)}
        val boxes=listOf(1L to doubleArrayOf(0.0,0.0,300.0,96.0,0.0,0.0,300.0,96.0),
            2L to doubleArrayOf(8.0,8.0,140.0,40.0,8.0,8.0,140.0,40.0))+
            (if(primary)listOf(3L to doubleArrayOf(8.0,52.0,120.0,40.0,8.0,52.0,120.0,40.0))
             else emptyList())
        for((handle,rect) in boxes){
            w.u64(handle)
            for(v in rect)w.num(v)
        }
        if(magic!=lav1)w.u32(0) // editor writes
        if(magic!=lav1 && magic!=0x3256414c && magic!=0x3356414c)w.u32(0) // projections
        repeat(10){w.u32(0xff000000.toInt())}
        w.u32(0) // field links
        return w.bytes()
    }
    private fun menuFrame(handle:Long,generation:Long):ByteArray {
        val w=Wire()
        // Private command 13: session field carries the owner-confirmed
        // per-open generation; Kotlin captures it for this popup only.
        w.u32(lav1);w.u64(generation);w.u64(0);w.u64(0);w.u32(1);w.u32(0)
        w.op(lav1,true,handle,0,0,0,true,false,"","",0,emptyList())
        return w.bytes()
    }
    private val actions=listOf(ActionCommand("rename","重命名"),ActionCommand("delete","删除",true),
        ActionCommand("share","分享"))
    private fun button()=view.findViewWithTag("menu") as Button

    @Test fun menuTriggerReportsOpenAndCommitsOneStableId() {
        open(lavf,5L,30,actions)
        val trigger=button()
        trigger.performClick()
        assertEquals(listOf(MenuFact(2L,1L,5L,1L)),ActionSink.menus)
        assertTrue(ActionSink.clicks.isEmpty())
        assertTrue(ActionSink.actions.isEmpty())
        view.menuNative(menuFrame(2L,5L))
        val window=shadowOf(RuntimeEnvironment.getApplication()).latestPopupWindow
        assertTrue(window.isShowing)
        val rows=window.contentView as ListView
        assertEquals(3,rows.adapter.count)
        assertFalse(rows.adapter.isEnabled(1))
        rows.performItemClick(rows.adapter.getView(0,null,rows),0,rows.adapter.getItemId(0))
        assertEquals(listOf("rename"),ActionSink.actions.map {it.id})
        assertEquals(5L,ActionSink.actions.single().generation)
        assertEquals(2L,ActionSink.actions.single().sequence)
        assertFalse(window.isShowing)
        rows.performItemClick(rows.adapter.getView(0,null,rows),0,rows.adapter.getItemId(0))
        assertEquals(1,ActionSink.actions.size)
    }

    @Test fun disabledItemAndFrameChangeRetireTheMenu() {
        open(lavg,7L,30,actions)
        button().performClick()
        view.menuNative(menuFrame(2L,7L))
        val window=shadowOf(RuntimeEnvironment.getApplication()).latestPopupWindow
        val rows=window.contentView as ListView
        rows.performItemClick(rows.adapter.getView(1,null,rows),1,rows.adapter.getItemId(1))
        assertTrue(ActionSink.actions.isEmpty())
        assertTrue(window.isShowing)
        // A new accepted frame closes the projection; stale rows cannot commit.
        view.stageNative(frame(lavg,8L,30,actions,update=true));view.applyNative();layoutWindow()
        assertFalse(window.isShowing)
        rows.performItemClick(rows.adapter.getView(0,null,rows),0,rows.adapter.getItemId(0))
        assertTrue(ActionSink.actions.isEmpty())
    }

    @Test fun oldAbi12KeepsOrdinaryButtonClicksAndRejectsMenuRole() {
        open(lavc,3L,3,emptyList())
        button().performClick()
        assertEquals(listOf(ClickFact(2L,1L,3L,1L,0)),ActionSink.clicks)
        assertTrue(ActionSink.menus.isEmpty())
        // The same role 30 record is not legal on an ABI12 host: parse rejects it.
        val bad=frame(lavc,4L,30,actions)
        assertThrows(IllegalArgumentException::class.java) {view.stageNative(bad)}
    }

    @Test fun dropdownPrimaryKeepsTheOrdinaryClickPath() {
        open(lavg,4L,30,actions,primary=true)
        (view.findViewWithTag("primary") as Button).performClick()
        assertEquals(1,ActionSink.clicks.size)
        assertEquals(0,ActionSink.clicks.single().kind)
        assertTrue(ActionSink.menus.isEmpty())
        button().performClick()
        assertEquals(1,ActionSink.menus.size)
    }

    @Test fun pauseBoundaryClosesPopupAndANewOpenStillWorks() {
        open(lavf,5L,30,actions)
        button().performClick()
        view.menuNative(menuFrame(2L,11L))
        val window=shadowOf(RuntimeEnvironment.getApplication()).latestPopupWindow
        assertTrue(window.isShowing)
        // Activity pause calls this lifecycle boundary; no business action.
        view.dismissActionMenu()
        assertFalse(window.isShowing)
        // Resume does not reopen; an explicit new open carries a new generation.
        view.menuNative(menuFrame(2L,12L))
        val reopened=shadowOf(RuntimeEnvironment.getApplication()).latestPopupWindow
        assertTrue(reopened.isShowing)
        assertNotSame(window,reopened)
        val rows=reopened.contentView as ListView
        rows.performItemClick(rows.adapter.getView(0,null,rows),0,rows.adapter.getItemId(0))
        assertEquals(12L,ActionSink.actions.single().generation)
        assertEquals("rename",ActionSink.actions.single().id)
    }

    @Test fun detachingTheViewClosesTheMenu() {
        open(lavg,5L,30,actions)
        button().performClick()
        view.menuNative(menuFrame(2L,13L))
        val window=shadowOf(RuntimeEnvironment.getApplication()).latestPopupWindow
        assertTrue(window.isShowing)
        val rows=window.contentView as ListView
        (view.parent as android.view.ViewGroup).removeView(view)
        assertFalse(window.isShowing)
        rows.performItemClick(rows.adapter.getView(0,null,rows),0,rows.adapter.getItemId(0))
        assertTrue(ActionSink.actions.isEmpty())
    }

    @Test fun abi16CarriesWeightAndTheSameMenuPayload() {
        open(lavg,9L,30,actions)
        button().performClick()
        assertEquals(1,ActionSink.menus.size)
        view.menuNative(menuFrame(2L,9L))
        val rows=(shadowOf(RuntimeEnvironment.getApplication()).latestPopupWindow).contentView as ListView
        rows.performItemClick(rows.adapter.getView(2,null,rows),2,rows.adapter.getItemId(2))
        assertEquals(listOf("share"),ActionSink.actions.map {it.id})
    }
}
