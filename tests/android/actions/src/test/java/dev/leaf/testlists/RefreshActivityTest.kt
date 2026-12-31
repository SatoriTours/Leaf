package dev.leaf.testlists

import android.os.Looper
import android.view.View
import android.widget.Button
import dev.leaf.runtime.LeafActivity
import dev.leaf.runtime.LeafRuntime
import dev.leaf.runtime.LeafView
import dev.leaf.runtime.NativeBridge
import java.lang.ref.WeakReference
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.time.Duration
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.android.controller.ActivityController
import org.robolectric.annotation.Config

class WakeActivity:LeafActivity() {
    override val leafLibrary="leaf_android_wake"
    var failures=0
        private set
    fun view():LeafView=leafView
    fun runtime():LeafRuntime=leafRuntime
    override fun onLeafFailure(error:Throwable){failures++}
    // The JNI substitute has no staged views until the test applies one.
    fun attachNow():Long {
        if(leafView.activityMount==0L)leafView.activityMount=leafRuntime.attach(leafView,360.0,640.0,1.0)
        return leafView.activityMount
    }
}

// Choreographer and JNI are substituted; the real LeafActivity scheduler,
// LeafRuntime wake seam, LeafView event paths and Android Looper are used.
@RunWith(RobolectricTestRunner::class)
@Config(sdk=[34],qualifiers="mdpi",shadows=[ActionSink::class],
    instrumentedPackages=["dev.leaf.runtime"])
class RefreshActivityTest {
    private lateinit var controller:ActivityController<WakeActivity>
    private lateinit var activity:WakeActivity
    private lateinit var view:LeafView

    @Before fun setUp() {
        org.robolectric.shadows.ShadowChoreographer.setPaused(true)
        org.robolectric.shadows.ShadowChoreographer.setFrameDelay(Duration.ofMillis(16))
        ActionSink.reset()
    }
    @After fun tearDown() {
        org.robolectric.shadows.ShadowChoreographer.setPaused(false)
        ActionSink.throwOnPhase=false
        if(::controller.isInitialized && !controller.get().isDestroyed)controller.pause().stop().destroy()
    }
    private fun drain(millis:Long=64) {
        if(millis<=0)return
        val looper=shadowOf(Looper.getMainLooper())
        repeat(maxOf(1,((millis+15)/16).toInt())){looper.idleFor(Duration.ofMillis(16))}
    }
    private val exact={n:Int->View.MeasureSpec.makeMeasureSpec(n,View.MeasureSpec.EXACTLY)}
    private fun layoutWindow(h:Int=640) {
        val decor=activity.window.decorView
        decor.measure(exact(360),exact(h));decor.layout(0,0,360,h)
    }
    private fun frame(revision:Long):ByteArray {
        val b=ByteBuffer.allocate(512).order(ByteOrder.LITTLE_ENDIAN)
        fun u32(v:Int){b.putInt(v)}
        fun u64(v:Long){b.putLong(v)}
        fun num(v:Double){b.putDouble(v)}
        fun str(v:String){val x=NativeBridge.encodeUtf8(v);b.putInt(x.size);b.put(x)}
        u32(0x3156414c);u64(7);u64(7);u64(revision);u32(2);u32(2)
        fun op(handle:Long,parent:Long,index:Int,kind:Int,click:Boolean,id:String,label:String){
            u32(0);u64(handle);u64(parent);u32(index);u32(kind);u32(1);u32(if(click)1 else 0)
            str(id);str(label)
        }
        op(1,0,0,0,false,"root","")
        op(2,1,0,3,true,"go","Go")
        u64(1);for(v in doubleArrayOf(0.0,0.0,300.0,96.0,0.0,0.0,300.0,96.0))num(v)
        u64(2);for(v in doubleArrayOf(8.0,8.0,140.0,40.0,8.0,8.0,140.0,40.0))num(v)
        return b.array().copyOf(b.position())
    }
    private fun navigationFrame(revision:Long):ByteArray {
        val b=ByteBuffer.allocate(1024).order(ByteOrder.LITTLE_ENDIAN)
        fun u32(v:Int){b.putInt(v)}
        fun u64(v:Long){b.putLong(v)}
        fun num(v:Double){b.putDouble(v)}
        fun str(v:String){val x=NativeBridge.encodeUtf8(v);b.putInt(x.size);b.put(x)}
        u32(0x3556414c);u64(7);u64(7);u64(revision);u32(3);u32(3)
        fun op(handle:Long,parent:Long,index:Int,kind:Int,id:String,back:Int,
               nav:Boolean){
            u32(0);u64(handle);u64(parent);u32(index);u32(kind);u32(1);u32(0)
            str(id);str("");str("");str("")
            u32(0);num(0.0)
            u32(0);u32(0)
            u32(back);u32(if(nav)1 else 0)
            if(nav){u64(10);u64(20);u64(30);u64(29);u32(2);u64(1)}
        }
        op(1,0,0,0,"root",0,false)
        op(2,1,0,12,"nav",1,true)
        op(3,2,0,2,"title",0,false)
        u64(1);for(v in doubleArrayOf(0.0,0.0,300.0,160.0,0.0,0.0,300.0,160.0))num(v)
        u64(2);for(v in doubleArrayOf(0.0,0.0,300.0,160.0,0.0,0.0,300.0,160.0))num(v)
        u64(3);for(v in doubleArrayOf(0.0,0.0,300.0,40.0,0.0,0.0,300.0,40.0))num(v)
        u32(0);u32(0)
        return b.array().copyOf(b.position())
    }
    private fun start() {
        controller=Robolectric.buildActivity(WakeActivity::class.java).setup()
        activity=controller.get();view=activity.view()
        layoutWindow()
        drain(64)
        activity.attachNow()
        val bytes=frame(1)
        view.bindNative(bytes);view.stageNative(bytes);view.applyNative();layoutWindow()
        drain(64)
        ActionSink.reset()
    }
    private fun button()=view.findViewWithTag("go") as Button
    private fun turns()=ActionSink.phases.count {it==3}

    @Test fun idleStopsFramesAndEveryWakeCoalescesToOneTurn() {
        start()
        drain(160)
        assertEquals(0,turns())
        // Two input facts before the next vsync share one frame callback.
        button().performClick()
        button().performClick()
        assertEquals(2,ActionSink.clicks.size)
        drain(16)
        assertEquals(1,turns())
        drain(160)
        assertEquals(1,turns())
        // A viewport change wakes another ordinary turn.
        view.measure(exact(360),exact(520));view.layout(0,0,360,520)
        drain(64)
        assertTrue(ActionSink.phases.count {it==3}>=2)
        val settled=turns()
        drain(160)
        assertEquals(settled,turns())
    }

    @Test fun pendingWorkFollowsVsyncUntilCompleteThenStops() {
        start()
        ActionSink.pendingQueue.addAll(listOf(true,true,false))
        button().performClick()
        drain(160)
        // One initial turn plus two pending follow-ups, then idle.
        assertEquals(3,turns())
        drain(160)
        assertEquals(3,turns())
    }

    @Test fun pauseStopsFramesAndResumeWakesOnce() {
        start()
        ActionSink.pendingWork=true
        button().performClick()
        drain(0)
        controller.pause()
        val paused=ActionSink.phases.size
        drain(160)
        assertEquals(paused,ActionSink.phases.size)
        ActionSink.pendingWork=false
        controller.resume()
        drain(64)
        assertEquals(1,ActionSink.phases.count {it==3})
        drain(160)
        assertEquals(1,ActionSink.phases.count {it==3})
    }

    @Test fun rejectedStaleTurnAndErrorDoNotSpinOrRepeat() {
        start()
        ActionSink.acceptTurn=false
        button().performClick()
        drain(160)
        assertEquals(1,turns())
        // A successful turn that reports failure stops all further frames.
        ActionSink.acceptTurn=true
        ActionSink.throwOnPhase=true
        button().performClick()
        drain(160)
        assertEquals(1,activity.failures)
        assertEquals(2,turns())
        drain(160)
        assertEquals(2,turns())
    }

    @Test fun backFactsWakeNextTurn() {
        start()
        val bytes=navigationFrame(2)
        view.disposeNative()
        view.bindNative(bytes);view.stageNative(bytes);view.applyNative();layoutWindow()
        drain(64)
        ActionSink.reset()
        assertEquals(0,turns())
        val request=view.beginBack()
        assertNotNull(request)
        assertEquals(listOf(0),ActionSink.backPhases)
        drain(16)
        assertEquals(1,turns())
        assertTrue(view.confirmBack(request!!))
        assertEquals(listOf(0,2),ActionSink.backPhases)
        drain(16)
        assertEquals(2,turns())
        drain(160)
        assertEquals(2,turns())
    }

    @Test fun rotatingPauseAfterExplicitPauseIsNotAnError() {
        start()
        val mount=view.activityMount
        val runtime=activity.runtime()
        assertTrue(runtime.pause(mount))
        ActionSink.acceptTurn=false
        ActionSink.acceptPause=true
        runtime.pauseWindow(mount,true)
        assertEquals(listOf(2,3,2),ActionSink.phases)
        assertEquals(0,activity.failures)
        ActionSink.acceptTurn=true
        runtime.resume(mount)
    }

    @Test fun rotatingPauseTurnExceptionStillAttemptsPause() {
        start()
        val mount=view.activityMount
        val runtime=activity.runtime()
        ActionSink.throwOnPhase=true
        ActionSink.acceptPause=true
        val error=assertThrows(IllegalStateException::class.java) {
            runtime.pauseWindow(mount,true)
        }
        assertEquals("injected turn failure",error.message)
        assertEquals(listOf(3,2),ActionSink.phases)
        assertEquals(0,activity.failures)
        ActionSink.throwOnPhase=false
    }

    @Test fun invalidMountPauseIsNotSwallowed() {
        start()
        val mount=view.activityMount
        val runtime=activity.runtime()
        ActionSink.acceptTurn=false
        ActionSink.acceptPause=false
        assertThrows(IllegalStateException::class.java) { runtime.pauseWindow(mount,true) }
        assertEquals(listOf(3,2),ActionSink.phases)
        ActionSink.phases.clear()
        assertThrows(IllegalStateException::class.java) { runtime.pauseWindow(mount,false) }
        assertEquals(listOf(2),ActionSink.phases)
        ActionSink.phases.clear()
        ActionSink.throwOnPhase=true
        val error=assertThrows(IllegalStateException::class.java) { runtime.pauseWindow(mount,true) }
        assertEquals("injected turn failure",error.message)
        assertEquals(listOf(3,2),ActionSink.phases)
        assertEquals(0,activity.failures)
        ActionSink.acceptTurn=true
        ActionSink.acceptPause=true
        ActionSink.throwOnPhase=false
    }

    @Test fun retainedRuntimeWeaklyClearsDestroyedActivity() {
        start()
        val runtime=activity.runtime()
        val field=LeafRuntime::class.java.getDeclaredField("wakeTarget").apply{isAccessible=true}
        val target=field.get(runtime) as? WeakReference<*>
        assertNotNull(target)
        assertSame(activity,target!!.get())
        controller.pause().stop().destroy()
        assertNull(field.get(runtime))
    }

    @Test fun destroyRemovesQueuedFrameCallback() {
        start()
        button().performClick()
        val before=turns()
        controller.pause().stop().destroy()
        drain(160)
        assertEquals(before,turns())
    }
}
