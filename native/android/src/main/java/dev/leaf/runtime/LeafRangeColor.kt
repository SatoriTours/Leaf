package dev.leaf.runtime

import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Canvas
import android.graphics.Paint
import android.os.Bundle
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.accessibility.AccessibilityNodeInfo
import android.view.ViewGroup
import android.widget.RadioButton
import android.widget.SeekBar
import kotlin.math.roundToInt

internal data class LeafRange(val low:Int,val high:Int,val step:Int,val accepted:Int,val readOnly:Boolean) {
    val limit get()=(high-low)/step
    val index get()=(accepted-low)/step
    companion object {
        fun read(int:()->Int):LeafRange {
            val low=int();val high=int();val step=int();val value=int()
            val readOnly=int().also{require(it in 0..1)}==1
            require(low==0 && (high==100 && step==5 || high==255 && step==1))
            require(value in low..high && (value-low)%step==0)
            return LeafRange(low,high,step,value,readOnly)
        }
    }
}

/** The stock track/thumb can preview a drag. Only an accepted Frame sets its idle position. */
internal class LeafRangeBar(context:Context,private val request:(LeafRangeBar,Int)->Boolean):SeekBar(context) {
    private var model:LeafRange?=null
    private var touching=false

    fun install(name:String,range:LeafRange,accent:Int){
        model=range
        retire()
        max=range.limit
        progress=range.index
        thumbTintList=ColorStateList.valueOf(accent)
        progressTintList=ColorStateList.valueOf(accent)
        contentDescription=name
        isFocusable=isEnabled && !range.readOnly
        isFocusableInTouchMode=isFocusable
        androidx.core.view.ViewCompat.setStateDescription(this,
            if(range.readOnly)"只读 · ${range.accepted}" else range.accepted.toString())
    }
    fun retire(){
        touching=false
        model?.let{progress=it.index}
    }
    private fun mutable()=isEnabled && model?.readOnly==false
    private fun propose(index:Int):Boolean {
        val range=model ?: return false
        val n=index.coerceIn(0,range.limit)
        return mutable() && n!=range.index && request(this,range.low+n*range.step)
    }

    override fun onTouchEvent(event:MotionEvent):Boolean {
        if(!mutable())return false
        if(event.actionMasked==MotionEvent.ACTION_DOWN)touching=true
        if(!touching)return false
        val handled=super.onTouchEvent(event)
        when(event.actionMasked){
            MotionEvent.ACTION_UP->{val cursor=progress;retire();if(handled)propose(cursor)}
            MotionEvent.ACTION_CANCEL,MotionEvent.ACTION_POINTER_DOWN->retire()
        }
        return handled
    }
    override fun onDetachedFromWindow(){retire();super.onDetachedFromWindow()}
    override fun onWindowFocusChanged(focused:Boolean){if(!focused)retire();super.onWindowFocusChanged(focused)}
    override fun onSizeChanged(w:Int,h:Int,oldw:Int,oldh:Int){retire();super.onSizeChanged(w,h,oldw,oldh)}

    override fun onKeyDown(keyCode:Int,event:KeyEvent):Boolean {
        val range=model ?: return super.onKeyDown(keyCode,event)
        val horizontal=if(layoutDirection==LAYOUT_DIRECTION_RTL)-1 else 1
        val target=when(keyCode){
            KeyEvent.KEYCODE_MOVE_HOME->0
            KeyEvent.KEYCODE_MOVE_END->range.limit
            KeyEvent.KEYCODE_DPAD_UP,KeyEvent.KEYCODE_PLUS,KeyEvent.KEYCODE_EQUALS->range.index+1
            KeyEvent.KEYCODE_DPAD_DOWN,KeyEvent.KEYCODE_MINUS->range.index-1
            KeyEvent.KEYCODE_DPAD_LEFT->range.index-horizontal
            KeyEvent.KEYCODE_DPAD_RIGHT->range.index+horizontal
            else->return super.onKeyDown(keyCode,event)
        }
        if(!mutable())return false
        propose(target)
        return true
    }

    @Suppress("DEPRECATION") // RangeInfo.obtain is available on the minSdk.
    override fun onInitializeAccessibilityNodeInfo(info:AccessibilityNodeInfo){
        super.onInitializeAccessibilityNodeInfo(info)
        val range=model ?: return
        info.rangeInfo=AccessibilityNodeInfo.RangeInfo.obtain(AccessibilityNodeInfo.RangeInfo.RANGE_TYPE_INT,
            range.low.toFloat(),range.high.toFloat(),range.accepted.toFloat())
        if(!mutable())for(action in rangeActions)info.removeAction(action)
    }
    override fun performAccessibilityAction(action:Int,args:Bundle?):Boolean {
        val range=model ?: return super.performAccessibilityAction(action,args)
        if(rangeActions.none{it.id==action})return super.performAccessibilityAction(action,args)
        if(!mutable())return false
        val index=when(action){
            AccessibilityNodeInfo.AccessibilityAction.ACTION_SET_PROGRESS.id->{
                val value=args?.getFloat(AccessibilityNodeInfo.ACTION_ARGUMENT_PROGRESS_VALUE,Float.NaN) ?: return false
                if(!value.isFinite() || value<range.low || value>range.high)return false
                ((value-range.low)/range.step).roundToInt()
            }
            AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_FORWARD.id->range.index+1
            else->range.index-1
        }
        return propose(index)
    }
    companion object {
        private val rangeActions=listOf(AccessibilityNodeInfo.AccessibilityAction.ACTION_SET_PROGRESS,
            AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_FORWARD,
            AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_BACKWARD)
    }
}

internal class LeafRatingStar(context:Context,private val request:(RadioButton,Long,Boolean)->Boolean):
    RadioButton(context),LeafCheckedControl {
    override val checkedBinding=CheckedBinding(this){_,_->false}
    override fun toggle(){
        if(isEnabled && !isChecked && checkedBinding.generation>0)request(this,checkedBinding.generation,true)
    }
    override fun dispatchKeyEvent(event:KeyEvent):Boolean {
        val step=when(event.keyCode){
            KeyEvent.KEYCODE_DPAD_RIGHT,KeyEvent.KEYCODE_DPAD_DOWN->1
            KeyEvent.KEYCODE_DPAD_LEFT,KeyEvent.KEYCODE_DPAD_UP->-1
            else->0
        }
        val row=parent as? ViewGroup
        if(step!=0 && isFocused && isEnabled && row!=null){
            if(event.action==KeyEvent.ACTION_DOWN){
                val stars=(0 until row.childCount).mapNotNull{row.getChildAt(it) as? LeafRatingStar}
                    .filter{it.isEnabled && it.isShown}.sortedBy{it.left}
                val i=stars.indexOf(this)
                val next=stars.getOrNull(i+step)
                if(i>=0 && next?.requestFocus()==true)next.performClick()
            }
            return true
        }
        return super.dispatchKeyEvent(event)
    }
}

/** The checked 8×8 alpha-composited projection comes from shared ColorPicker. */
internal class LeafColorPreview(context:Context):View(context){
    private var colors:IntArray?=null
    private val paint=Paint()
    fun install(title:String,pixels:IntArray){
        colors=pixels
        contentDescription=title
        importantForAccessibility=IMPORTANT_FOR_ACCESSIBILITY_YES
        invalidate()
    }
    override fun onDraw(canvas:Canvas){
        super.onDraw(canvas)
        val pixels=colors ?: return
        for(y in 0..7)for(x in 0..7){
            paint.color=pixels[y*8+x]
            // Adjacent cells share the same whole-pixel edge even at 34 DIP.
            canvas.drawRect((width*x/8).toFloat(),(height*y/8).toFloat(),
                (width*(x+1)/8).toFloat(),(height*(y+1)/8).toFloat(),paint)
        }
    }
}
