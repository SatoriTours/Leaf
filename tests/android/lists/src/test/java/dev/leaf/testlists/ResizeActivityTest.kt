package dev.leaf.testlists

import android.os.Looper
import android.view.View
import dev.leaf.runtime.*
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.*
import java.time.Duration

class ResizeActivity:LeafActivity(){
    override val leafLibrary="leaf_android"
    val viewport get()=leafView
    var failures=0
    override fun onLeafFailure(error:Throwable){failures++}
}
@RunWith(RobolectricTestRunner::class)
@Config(sdk=[34],qualifiers="mdpi",shadows=[InputSink::class],instrumentedPackages=["dev.leaf.runtime"])
class ResizeActivityTest {
    @Test fun rollbackKeepsFramesAndAcceptsNextLayoutExactlyOnce()=exercise(true)
    @Test fun failedReplayStopsFurtherFramesAndResizes()=exercise(false)
    private fun exercise(recovered:Boolean){
        org.robolectric.shadows.ShadowChoreographer.setPaused(true)
        org.robolectric.shadows.ShadowChoreographer.setFrameDelay(Duration.ofMillis(16))
        InputSink.next=0
        val controller=Robolectric.buildActivity(ResizeActivity::class.java).setup()
        val a=controller.get();val v=a.viewport;val looper=shadowOf(Looper.getMainLooper())
        fun drain(){looper.idleFor(Duration.ofMillis(48))}
        fun layout(h:Int){
            v.measure(View.MeasureSpec.makeMeasureSpec(360,View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(h,View.MeasureSpec.EXACTLY));v.layout(0,0,360,h)
        }
        drain();layout(600);drain()
        assertEquals(7L,v.activityMount)
        InputSink.sizes.clear();InputSink.next=if(recovered)7 else 6
        layout(320);drain()
        assertEquals(listOf(320),InputSink.sizes)
        assertEquals(if(recovered)0 else 1,a.failures)
        val count=InputSink.phases.count {it==3}
        InputSink.next=0
        layout(526);layout(525);drain();drain()
        assertEquals(if(recovered)listOf(320,525) else listOf(320),InputSink.sizes)
        assertEquals(recovered,InputSink.phases.count {it==3}>count)
        assertEquals(7L,v.activityMount)
        controller.pause().stop().destroy()
    }
}
