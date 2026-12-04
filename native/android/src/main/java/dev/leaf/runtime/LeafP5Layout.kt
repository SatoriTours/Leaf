package dev.leaf.runtime

import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Rect
import android.os.Bundle
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.ScrollView
import androidx.core.view.ViewCompat
import kotlin.math.roundToInt

/** Only this viewport scrolls; the shared planner owns all row geometry. */
internal class LeafP5Viewport(context:Context,private val toolbar:Boolean):ScrollView(context) {
    init {
        isVerticalScrollBarEnabled=true
        isHorizontalScrollBarEnabled=false
        overScrollMode=OVER_SCROLL_IF_CONTENT_SCROLLS
        isFocusableInTouchMode=true
    }

    override fun dispatchKeyEvent(event:KeyEvent):Boolean {
        val code=event.keyCode
        if(toolbar){
            val row=(getChildAt(0) as? ViewGroup)?.getChildAt(0) as? ViewGroup
            if(row!=null){
                val tools=(0 until row.childCount).map(row::getChildAt)
                    .filter{it.isEnabled && it.isShown && it.isFocusable}
                val i=tools.indexOf(findFocus())
                val next=when(code){
                    KeyEvent.KEYCODE_MOVE_HOME->0
                    KeyEvent.KEYCODE_MOVE_END->tools.lastIndex
                    KeyEvent.KEYCODE_DPAD_LEFT->i-1
                    KeyEvent.KEYCODE_DPAD_RIGHT->i+1
                    KeyEvent.KEYCODE_TAB->i+if(event.isShiftPressed)-1 else 1
                    else->-1
                }
                val target=tools.getOrNull(next)
                if(target!=null && (i>=0 || code==KeyEvent.KEYCODE_MOVE_HOME ||
                        code==KeyEvent.KEYCODE_MOVE_END || code==KeyEvent.KEYCODE_TAB)){
                    if(event.action==KeyEvent.ACTION_DOWN){
                        target.isFocusableInTouchMode=true
                        target.requestFocus()
                        val r=Rect(0,0,target.width,target.height)
                        offsetDescendantRectToMyCoords(target,r)
                        // ScrollView expects an unscrolled rectangle in its direct child's space.
                        r.offset(scrollX,scrollY)
                        scrollBy(0,computeScrollDeltaToGetChildRectOnScreen(r))
                    }
                    return true
                }
            }
        }
        if(code==KeyEvent.KEYCODE_MOVE_HOME || code==KeyEvent.KEYCODE_MOVE_END){
            if(event.action==KeyEvent.ACTION_DOWN)scrollTo(0,if(code==KeyEvent.KEYCODE_MOVE_HOME)0
                else getChildAt(0)?.height ?: 0)
            return true
        }
        return super.dispatchKeyEvent(event)
    }
}

internal data class LeafSplit(val ratio:Int,val min:Int,val max:Int,val leftMin:Int,val rightMin:Int)

/** Accepted state is installed from a frame; gestures and accessibility only request it. */
internal class LeafDivider(context:Context,private val revision:()->Long,
    private val request:(LeafDivider,Long,Int)->Boolean):View(context) {
    private val paint=Paint(Paint.ANTI_ALIAS_FLAG)
    private var ink=0
    private var accent=0
    private var spec=LeafSplit(500,250,750,0,0)
    private data class Drag(val pointer:Int,val offset:Float,val revision:Long)
    private var drag:Drag?=null

    init {
        isFocusableInTouchMode=true
        importantForAccessibility=IMPORTANT_FOR_ACCESSIBILITY_YES
    }

    fun install(label:String,data:LeafSplit,colors:List<Int>){
        if(!isEnabled || spec!=data)cancelDrag()
        spec=data
        contentDescription=label
        ViewCompat.setStateDescription(this,"${data.ratio/10}%")
        ink=colors[7];accent=colors[4]
        invalidate()
    }

    fun cancelDrag(){
        if(drag!=null){
            drag=null
            parent?.requestDisallowInterceptTouchEvent(false)
            invalidate()
        }
    }

    override fun onDetachedFromWindow(){cancelDrag();super.onDetachedFromWindow()}
    override fun onWindowFocusChanged(hasWindowFocus:Boolean){
        super.onWindowFocusChanged(hasWindowFocus)
        if(!hasWindowFocus)cancelDrag()
    }
    override fun onFocusChanged(gainFocus:Boolean,direction:Int,previouslyFocusedRect:Rect?){
        super.onFocusChanged(gainFocus,direction,previouslyFocusedRect)
        if(!gainFocus)cancelDrag()
        invalidate()
    }
    override fun onLayout(changed:Boolean,left:Int,top:Int,right:Int,bottom:Int){
        if(changed)cancelDrag()
    }
    override fun onDraw(canvas:Canvas){
        super.onDraw(canvas)
        paint.color=if(isEnabled && (isFocused || drag!=null))accent else ink
        val x=width/2f
        paint.strokeWidth=resources.displayMetrics.density*(if(isFocused)3f else 2f)
        canvas.drawLine(x,0f,x,height.toFloat(),paint)
    }

    private fun submit(epoch:Long,value:Int):Boolean {
        val next=value.coerceIn(spec.min,spec.max)
        return isEnabled && epoch==revision() && next!=spec.ratio && request(this,epoch,next)
    }

    override fun onTouchEvent(e:MotionEvent):Boolean {
        if(!isEnabled){cancelDrag();return false}
        when(e.actionMasked){
            MotionEvent.ACTION_DOWN->{
                requestFocus()
                drag=Drag(e.getPointerId(0),e.x,revision())
                parent?.requestDisallowInterceptTouchEvent(true)
                invalidate()
            }
            MotionEvent.ACTION_CANCEL,MotionEvent.ACTION_POINTER_DOWN->cancelDrag()
            MotionEvent.ACTION_UP->{
                val d=drag
                cancelDrag()
                val available=(parent as? View)?.width?.minus(width) ?: 0
                if(d!=null && e.getPointerId(0)==d.pointer && available>0 && e.x!=d.offset)
                    submit(d.revision,((left+e.x-d.offset)*1000f/available).roundToInt())
            }
        }
        return true
    }

    override fun onKeyDown(keyCode:Int,event:KeyEvent):Boolean {
        if(!isEnabled)return super.onKeyDown(keyCode,event)
        val value=when(keyCode){
            KeyEvent.KEYCODE_ESCAPE->{cancelDrag();return true}
            KeyEvent.KEYCODE_MOVE_HOME->spec.min
            KeyEvent.KEYCODE_MOVE_END->spec.max
            KeyEvent.KEYCODE_DPAD_LEFT->spec.ratio-10
            KeyEvent.KEYCODE_DPAD_RIGHT->spec.ratio+10
            else->return super.onKeyDown(keyCode,event)
        }
        cancelDrag()
        submit(revision(),value)
        return true
    }

    override fun onInitializeAccessibilityNodeInfo(info:AccessibilityNodeInfo){
        super.onInitializeAccessibilityNodeInfo(info)
        info.className="android.widget.SeekBar"
        info.rangeInfo=AccessibilityNodeInfo.RangeInfo.obtain(
            AccessibilityNodeInfo.RangeInfo.RANGE_TYPE_FLOAT,spec.min/10f,spec.max/10f,spec.ratio/10f)
        if(isEnabled){
            info.addAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_SET_PROGRESS)
            if(spec.ratio>spec.min)info.addAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_BACKWARD)
            if(spec.ratio<spec.max)info.addAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_FORWARD)
        }
    }

    override fun performAccessibilityAction(action:Int,args:Bundle?):Boolean {
        val ratio=when(action){
            AccessibilityNodeInfo.AccessibilityAction.ACTION_SET_PROGRESS.id->{
                if(args?.containsKey(AccessibilityNodeInfo.ACTION_ARGUMENT_PROGRESS_VALUE)!=true)return false
                val progress=args.getFloat(AccessibilityNodeInfo.ACTION_ARGUMENT_PROGRESS_VALUE)
                if(!progress.isFinite())return false
                (progress*10).roundToInt()
            }
            AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_FORWARD.id->spec.ratio+10
            AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_BACKWARD.id->spec.ratio-10
            else->return super.performAccessibilityAction(action,args)
        }
        cancelDrag()
        return submit(revision(),ratio)
    }
}
