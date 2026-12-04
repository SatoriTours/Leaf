package dev.leaf.runtime

import android.content.Context
import android.view.KeyEvent
import android.widget.ScrollView
import kotlin.math.roundToInt

/** The owner plans the anchor. The native viewport reports actual user offsets. */
internal class LeafMessageViewport(context:Context,
    private val moved:(LeafMessageViewport,Double)->Int,
    private val report:(LeafMessageViewport,Int)->Boolean):ScrollView(context) {
    private var pending:Double?=null
    private var positioning=false
    private var active=false
    private var unread=0
    private var lastReported=0
    private val notify=Runnable {
        if(active && isAttachedToWindow && unread!=lastReported && report(this,unread))
            lastReported=unread
    }
    private val density get()=resources.displayMetrics.density.toDouble()

    init {
        isVerticalScrollBarEnabled=true
        isHorizontalScrollBarEnabled=false
        isFocusableInTouchMode=true
        overScrollMode=OVER_SCROLL_IF_CONTENT_SCROLLS
    }

    fun install(offset:Double,count:Int){
        pending=offset
        unread=count
        requestLayout()
        queueReport()
    }
    private fun queueReport(){
        removeCallbacks(notify)
        if(active && isAttachedToWindow && unread!=lastReported)post(notify)
    }
    fun active(value:Boolean){
        if(active && !value){
            active=false
            cancelPendingInputEvents()
            // Replace any in-flight native fling with a stopped trajectory.
            super.fling(0)
        }
        active=value
        queueReport()
    }
    override fun onAttachedToWindow(){
        super.onAttachedToWindow()
        queueReport()
    }
    override fun onDetachedFromWindow(){
        active(false)
        pending=null
        super.onDetachedFromWindow()
    }
    override fun fling(velocityY:Int){
        if(active)super.fling(velocityY)
    }

    override fun onLayout(changed:Boolean,l:Int,t:Int,r:Int,b:Int){
        val receipt=pending
        positioning=receipt!=null
        try {
            super.onLayout(changed,l,t,r,b)
            if(receipt!=null){
                pending=null
                scrollTo(0,(receipt*density).roundToInt())
            }
        } finally {positioning=false}
    }

    override fun onScrollChanged(x:Int,y:Int,oldX:Int,oldY:Int){
        super.onScrollChanged(x,y,oldX,oldY)
        if(active && !positioning && pending==null && y!=oldY){
            val count=moved(this,y/density)
            if(count>=0){unread=count;queueReport()}
        }
    }

    override fun dispatchKeyEvent(event:KeyEvent):Boolean {
        if(active && event.keyCode in listOf(KeyEvent.KEYCODE_MOVE_HOME,KeyEvent.KEYCODE_MOVE_END)){
            if(event.action==KeyEvent.ACTION_DOWN)scrollTo(0,
                if(event.keyCode==KeyEvent.KEYCODE_MOVE_HOME)0 else getChildAt(0)?.height ?: 0)
            return true
        }
        return super.dispatchKeyEvent(event)
    }
}
