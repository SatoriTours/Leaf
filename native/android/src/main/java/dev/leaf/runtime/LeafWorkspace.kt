package dev.leaf.runtime

import android.content.Context
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.widget.FrameLayout
import kotlin.math.abs

internal data class LeafWorkspaceSpec(val grid:Boolean,val disabled:Boolean,
    val panels:List<Panel>,val splits:Map<Int,Int>) {
    data class Panel(val id:String,val locked:Boolean,val visible:Boolean)
    companion object {
        fun id(str:()->String)=str().also{require(it.matches(Regex("[a-zA-Z0-9_-]{1,48}")))}
        fun read(int:()->Int,str:()->String):LeafWorkspaceSpec {
            fun flag()=int().also{require(it in 0..1)}==1
            val grid=flag()
            val disabled=flag()
            val panels=List(int().also{require(it in 1..8)}){
                Panel(id(str),flag(),flag())
            }
            require(panels.map{it.id}.toSet().size==panels.size && panels.any{it.visible})
            require(!grid || panels.all{it.visible})
            val n=int().also{require(it in 0..7 && (!grid || it==0))}
            val splits=buildMap {
                repeat(n){
                    val index=int().also{require(it in 0..14 && !containsKey(it))}
                    put(index,int().also{require(it in 1..2)})
                }
            }
            return LeafWorkspaceSpec(grid,disabled,panels,splits)
        }
    }
}

/** Drag state is only a native pointer receipt; geometry remains the accepted frame. */
internal class LeafWorkspace(context:Context,private val fact:(View,Int,Double,Double)->Boolean):FrameLayout(context){
    private data class Drag(val grip:View,val pointer:Int,val x:Float,val y:Float,var moved:Boolean=false)
    private val slop=ViewConfiguration.get(context).scaledTouchSlop
    private var grips=emptyMap<View,Int>()
    private var drag:Drag?=null
    private var swallowing=false
    private var foreground=false

    fun install(modelGrips:Map<View,Int>,active:Boolean){
        cancelGesture()
        grips=modelGrips
        foreground=active
    }
    fun foreground(active:Boolean){
        foreground=active
        if(!active)cancelGesture()
    }
    private fun cancelGesture(){
        drag?.grip?.isPressed=false
        drag=null
        parent?.requestDisallowInterceptTouchEvent(false)
    }
    override fun onDetachedFromWindow(){
        foreground(false)
        super.onDetachedFromWindow()
    }
    override fun onWindowFocusChanged(focused:Boolean){
        if(!focused)cancelGesture()
        super.onWindowFocusChanged(focused)
    }
    override fun onSizeChanged(w:Int,h:Int,oldw:Int,oldh:Int){
        cancelGesture()
        super.onSizeChanged(w,h,oldw,oldh)
    }
    override fun dispatchTouchEvent(ev:MotionEvent):Boolean {
        if(ev.actionMasked==MotionEvent.ACTION_DOWN){
            cancelGesture()
            swallowing=false
            val grip=grips.keys.lastOrNull{it.isEnabled && it.isShown &&
                ev.x>=it.left && ev.x<it.right && ev.y>=it.top && ev.y<it.bottom}
            if(foreground && grip!=null){
                drag=Drag(grip,ev.getPointerId(0),ev.x,ev.y)
                grip.isPressed=true
                swallowing=true
                parent?.requestDisallowInterceptTouchEvent(true)
            }
        }
        if(!swallowing)return super.dispatchTouchEvent(ev)
        val receipt=drag
        val i=if(receipt==null)-1 else ev.findPointerIndex(receipt.pointer)
        if(receipt!=null && i>=0 && ev.actionMasked==MotionEvent.ACTION_MOVE)
            receipt.moved=receipt.moved || abs(ev.getX(i)-receipt.x)>slop || abs(ev.getY(i)-receipt.y)>slop
        when(ev.actionMasked){
            MotionEvent.ACTION_POINTER_DOWN,MotionEvent.ACTION_POINTER_UP->cancelGesture()
            MotionEvent.ACTION_UP,MotionEvent.ACTION_CANCEL->{
                cancelGesture()
                swallowing=false
                if(ev.actionMasked==MotionEvent.ACTION_UP && receipt!=null && i>=0){
                    val x=ev.getX(i);val y=ev.getY(i)
                    if(receipt.moved || abs(x-receipt.x)>slop || abs(y-receipt.y)>slop){
                        val scale=resources.displayMetrics.density
                        fact(receipt.grip,0,x.toDouble()/scale,y.toDouble()/scale)
                    }else if(x>=receipt.grip.left && x<receipt.grip.right && y>=receipt.grip.top && y<receipt.grip.bottom)
                        receipt.grip.performClick()
                }
            }
        }
        return true
    }
    override fun dispatchKeyEvent(event:KeyEvent):Boolean {
        if(swallowing && event.keyCode==KeyEvent.KEYCODE_ESCAPE){
            cancelGesture()
            return true
        }
        val view=findFocus()
        val axis=grips[view] ?: 0
        if(foreground && axis!=0 && view?.isEnabled==true){
            val code=when(event.keyCode){
                KeyEvent.KEYCODE_DPAD_LEFT->if(axis==1)1 else 0
                KeyEvent.KEYCODE_DPAD_RIGHT->if(axis==1)2 else 0
                KeyEvent.KEYCODE_DPAD_UP->if(axis==2)1 else 0
                KeyEvent.KEYCODE_DPAD_DOWN->if(axis==2)2 else 0
                KeyEvent.KEYCODE_MOVE_HOME->3
                KeyEvent.KEYCODE_MOVE_END->4
                else->0
            }
            if(code!=0){
                if(event.action==KeyEvent.ACTION_DOWN && event.repeatCount==0)fact(view,code,0.0,0.0)
                return true
            }
        }
        return super.dispatchKeyEvent(event)
    }
}
