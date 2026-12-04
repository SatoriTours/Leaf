package dev.leaf.runtime

import android.content.Context
import android.graphics.Color
import android.view.Gravity
import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.AbsListView
import android.widget.BaseAdapter
import android.widget.ListView
import android.widget.TextView
import kotlin.math.roundToInt

internal data class LeafSelectModel(val editable:Boolean,val selected:Int,val initial:Int,val rows:List<Option>){
    data class Option(val key:String,val label:String,val disabled:Boolean,val previous:Int,val next:Int)
    companion object {
        fun read(int:()->Int,str:()->String):LeafSelectModel {
            val editable=int().also{require(it in 0..1)}==1
            val selected=int()-1
            val initial=int()-1
            val n=int().also{require(it in 1..16)}
            fun name(limit:Int)=str().also{require(it.isNotBlank() && '\u0000' !in it && it.toByteArray().size<=limit)}
            val rows=List(n){
                Option(name(128),name(160),int().also{require(it in 0..1)}==1,int()-1,int()-1)
            }
            require(rows.map{it.key}.toSet().size==n)
            fun allowed(i:Int)=i in 0 until n && !rows[i].disabled
            require(selected==-1 || allowed(selected))
            require(initial==(if(selected>=0)selected else rows.indexOfFirst{!it.disabled}) && (editable || initial>=0))
            require(rows.all{row->
                if(initial<0)row.previous==-1 && row.next==-1
                else allowed(row.previous) && allowed(row.next)
            })
            return LeafSelectModel(editable,selected,initial,rows)
        }
    }
}

/** The cursor is transient. Neither keyboard focus nor touching a row accepts it. */
internal class LeafSelectList(context:Context,private val request:(LeafSelectList,String)->Boolean):ListView(context){
    private data class RowReceipt(val model:LeafSelectModel,val key:String)
    private var model:LeafSelectModel?=null
    private var cursor=-1
    private var colors:List<Int> = emptyList()
    private val rowHeight get()=(32*resources.displayMetrics.density).roundToInt()
    val editable get()=model?.editable==true

    init {
        divider=null
        dividerHeight=0
        choiceMode=CHOICE_MODE_NONE
        setItemsCanFocus(false)
        descendantFocusability=FOCUS_BLOCK_DESCENDANTS
        setSelector(android.R.color.transparent)
        setOnItemClickListener {_,view,position,_->
            val current=model ?: return@setOnItemClickListener
            val row=current.rows.getOrNull(position) ?: return@setOnItemClickListener
            val receipt=view?.tag as? RowReceipt ?: return@setOnItemClickListener
            if(receipt.model!==current || receipt.key!=row.key || row.disabled)return@setOnItemClickListener
            moveTo(position)
            request(this,row.key)
        }
    }

    private class ChoiceRow(context:Context):TextView(context){
        var accepted=false
        override fun onInitializeAccessibilityNodeInfo(info:AccessibilityNodeInfo){
            super.onInitializeAccessibilityNodeInfo(info)
            info.isSelected=accepted
        }
    }
    private val rows=object:BaseAdapter(){
        override fun getCount()=model?.rows?.size ?: 0
        override fun getItem(position:Int)=checkNotNull(model).rows[position]
        override fun getItemId(position:Int)=position.toLong()
        override fun areAllItemsEnabled()=false
        override fun isEnabled(position:Int)=!getItem(position).disabled
        override fun getView(position:Int,convertView:View?,parent:ViewGroup):View {
            val source=checkNotNull(model)
            val row=source.rows[position]
            val dp=resources.displayMetrics.density
            return (convertView as? ChoiceRow ?: ChoiceRow(context)).apply{
                layoutParams=AbsListView.LayoutParams(-1,rowHeight)
                gravity=Gravity.CENTER_VERTICAL
                setPadding((10*dp).roundToInt(),0,(10*dp).roundToInt(),0)
                setSingleLine()
                ellipsize=android.text.TextUtils.TruncateAt.END
                textSize=14f
                text=row.label
                accepted=position==source.selected
                isEnabled=!row.disabled
                setTextColor(if(row.disabled)colors[3] else colors[2])
                tag=RowReceipt(source,row.key)
                setBackgroundColor(if(position==cursor)colors[9] else colors[1])
                androidx.core.view.ViewCompat.setStateDescription(this,if(accepted)"已选中" else null)
            }
        }
    }

    fun install(next:LeafSelectModel,palette:List<Int>){
        val old=model
        val key=old?.rows?.getOrNull(cursor)?.key
        if(old!=next){
            model=next
            cursor=if(old?.selected!=next.selected)next.initial
                else next.rows.indexOfFirst{it.key==key && !it.disabled}.takeIf{it>=0} ?: next.initial
        }
        colors=palette
        setBackgroundColor(palette[1])
        isFocusable=!next.editable
        isFocusableInTouchMode=!next.editable
        if(adapter!==rows)adapter=rows else rows.notifyDataSetChanged()
        moveTo(cursor)
    }

    private fun moveTo(index:Int){
        cursor=index
        for(i in 0 until childCount)
            getChildAt(i).setBackgroundColor(if(firstVisiblePosition+i==cursor)colors[9] else colors[1])
        if(index>=0 && (index<firstVisiblePosition || index>lastVisiblePosition))setSelectionFromTop(index,0)
    }

    fun command(key:Int):Boolean {
        val current=model ?: return false
        val origin=current.rows.getOrNull(cursor)
        val next=when(key){
            KeyEvent.KEYCODE_DPAD_UP->origin?.previous ?: current.initial
            KeyEvent.KEYCODE_DPAD_DOWN->origin?.next ?: current.initial
            KeyEvent.KEYCODE_MOVE_HOME->if(current.editable)return false else current.rows.indexOfFirst{!it.disabled}
            KeyEvent.KEYCODE_MOVE_END->if(current.editable)return false else current.rows.indexOfLast{!it.disabled}
            KeyEvent.KEYCODE_ENTER,KeyEvent.KEYCODE_NUMPAD_ENTER,KeyEvent.KEYCODE_DPAD_CENTER->{
                if(origin!=null && !origin.disabled)request(this,origin.key)
                return true
            }
            else->return false
        }
        moveTo(next)
        return true
    }
}
