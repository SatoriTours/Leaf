package dev.leaf.runtime

import android.content.Context
import android.graphics.Color
import android.graphics.Rect
import android.graphics.drawable.ColorDrawable
import android.graphics.drawable.GradientDrawable
import android.text.TextUtils
import android.view.Gravity
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.widget.BaseAdapter
import android.widget.Button
import android.widget.CheckBox
import android.widget.ListView
import android.widget.TableLayout
import android.widget.TableRow
import android.widget.TextView
import androidx.core.view.ViewCompat
import androidx.core.view.accessibility.AccessibilityNodeInfoCompat.AccessibilityActionCompat
import kotlin.math.roundToInt

internal data class LeafDataColumn(val id:String,val label:String,val numeric:Boolean,val sortable:Boolean)
internal data class LeafDataRow(val id:String,val disabled:Boolean,val selected:Boolean,val cells:List<String>,
    val ownerIndex:Int=-1,val depth:Int=0,val branch:Int=0,val parent:String="") {
    val disclosure:Int get()=when(branch){1,4->4;2->5;else->-1}
}
internal data class LeafData(val columns:List<LeafDataColumn>,val rows:List<LeafDataRow>,
    val selectRows:Boolean,val sort:String,val descending:Boolean,val tree:Boolean=false) {
    companion object {
        fun readTree(int:()->Int,str:()->String):LeafData {
            fun flag()=int().also{require(it in 0..1)}==1
            val ids=hashSetOf<String>()
            val indices=hashSetOf<Int>()
            val path=mutableListOf<LeafDataRow>()
            var selected=false
            var budget=0
            fun field(max:Int,empty:Boolean=false)=str().also{
                val n=it.toByteArray(Charsets.UTF_8).size
                budget+=n
                require(n<=max && (empty || n>0) && '\u0000' !in it && budget<=512*1024)
            }
            val rows=List(int().also{require(it in 0..4096)}){
                val index=int().also{require(it in 0..4095 && indices.add(it))}
                val depth=int().also{require(it in 0..31 && it<=path.size)}
                val branch=int().also{require(it in 0..4)}
                val id=field(128).also{require(ids.add(it))}
                val parent=field(128,true)
                while(path.size>depth)path.removeAt(path.lastIndex)
                val owner=path.lastOrNull()
                require(parent==(owner?.id ?: "") && (owner==null || owner.branch==2))
                val name=field(1024)
                val disabled=flag()
                val chosen=flag()
                if(chosen){require(!selected && !disabled);selected=true}
                LeafDataRow(id,disabled,chosen,listOf(name),index,depth,branch,parent).also{path.add(it)}
            }
            return LeafData(emptyList(),rows,true,"",false,tree=true)
        }
        fun read(report:Boolean,int:()->Int,str:()->String):LeafData {
            fun flag()=int().also{require(it in 0..1)}==1
            fun valid(s:String,max:Int,empty:Boolean=false)=s.also{
                require((empty || it.isNotEmpty()) && '\u0000' !in it && it.toByteArray(Charsets.UTF_8).size<=max)
            }
            val columns=List(int().also{require(it in 1..(if(report)3 else 2))}){
                LeafDataColumn(valid(str(),128),valid(str(),1024),flag(),flag())
            }
            require(columns.map{it.id}.toSet().size==columns.size)
            var budget=0
            val rows=List(int().also{require(it in 0..(if(report)3 else 4096))}){
                val id=valid(str(),128)
                val disabled=flag()
                val selected=flag()
                require(!disabled || !selected)
                budget+=id.toByteArray(Charsets.UTF_8).size
                val cells=columns.map{col->
                    valid(str(),2048,true).also {
                        if(col.numeric && it.isNotEmpty())require(it.toLongOrNull()!=null)
                        budget+=it.toByteArray(Charsets.UTF_8).size
                        require(budget<=512*1024)
                    }
                }
                LeafDataRow(id,disabled,selected,cells)
            }
            require(rows.map{it.id}.toSet().size==rows.size)
            val selectRows=flag()
            val sort=str()
            val descending=flag()
            require(if(report)selectRows && (sort.isEmpty() || columns.any{it.id==sort && it.sortable})
                else sort.isEmpty() && rows.count{it.selected}<=1 && (selectRows || rows.none{it.selected}))
            return LeafData(columns,rows,selectRows,sort,descending)
        }
    }
}

internal class LeafDataList(context:Context,private val revision:()->Long,
    private val send:(View,Long,Int,Int)->Boolean):ListView(context) {
    private var model:LeafData?=null
    private var colors=emptyList<Int>()
    private var cursor=""
    private data class Entry(val id:String,val revision:Long,val time:Long,val branch:Boolean=false)
    private var pressed:Entry?=null
    private var lastTap:Entry?=null
    private data class Press(val entry:Entry,val code:Int)
    private var keyPress:Press?=null
    private fun dip(dp:Int)=(resources.displayMetrics.density*dp).roundToInt()

    init {
        isFocusableInTouchMode=true
        choiceMode=CHOICE_MODE_NONE
        adapter=object:BaseAdapter(){
            override fun getCount()=model?.rows?.size ?: 0
            override fun getItem(position:Int)=checkNotNull(model).rows[position]
            override fun getItemId(position:Int)=position.toLong()
            override fun areAllItemsEnabled()=false
            override fun isEnabled(position:Int)=this@LeafDataList.isEnabled &&
                model?.rows?.getOrNull(position)?.disabled==false
            override fun getView(position:Int,convertView:View?,parent:ViewGroup):View {
                val row=getItem(position)
                val label=row.cells.joinToString(" · ")
                return ((convertView as? TextView) ?: TextView(context).apply {
                    gravity=Gravity.CENTER_VERTICAL
                    maxLines=2
                    ellipsize=TextUtils.TruncateAt.END
                    minHeight=dip(40)
                    setPadding(dip(8),dip(2),dip(8),dip(2))
                }).apply {
                    isEnabled=isEnabled(position)
                    tag=row.id
                    contentDescription=label
                    isActivated=row.selected
                    if(model?.tree==true)installTreeRow(this,row,label)
                    else {
                        text=label
                        ViewCompat.setStateDescription(this,if(row.selected)"已选中" else null)
                    }
                    setTextColor(colors[if(isEnabled)2 else 3])
                    paintRow(this,row)
                }
            }
        }
        onItemClickListener=android.widget.AdapterView.OnItemClickListener { _,child,index,_ ->
            val row=model?.rows?.getOrNull(index) ?: return@OnItemClickListener
            val epoch=revision()
            val pointer=pressed
            pressed=null
            if(child?.tag!=row.id || row.disabled ||
                (pointer!=null && (pointer.id!=row.id || pointer.revision!=epoch)))return@OnItemClickListener
            if(model?.tree==true){
                cursor=row.id
                if(pointer?.branch==true){
                    if(row.disclosure>=0)submit(row.id,epoch,row.disclosure)
                } else submit(row.id,epoch,0)
                return@OnItemClickListener
            }
            val previous=lastTap
            val double=pointer!=null && previous?.id==row.id &&
                pointer.time-previous.time in 0..ViewConfiguration.getDoubleTapTimeout().toLong()
            lastTap=if(double)null else pointer
            cursor=row.id
            submit(row.id,epoch,if(double || model?.selectRows!=true)1 else 0)
        }
        onItemLongClickListener=android.widget.AdapterView.OnItemLongClickListener { _,child,index,_ ->
            val row=model?.rows?.getOrNull(index)
            val pointer=pressed
            if(model?.tree==true || row==null || child?.tag!=row.id || pointer?.id!=row.id)
                return@OnItemLongClickListener false
            lastTap=null
            submit(row.id,pointer.revision,1)
        }
    }

    fun install(title:String,data:LeafData,palette:List<Int>){
        contentDescription=title
        if(model==data && colors==palette)return
        val before=model
        val top=firstVisiblePosition
        val offset=getChildAt(0)?.top ?: 0
        colors=palette
        model=data
        if(before?.rows?.map{it.id}!=data.rows.map{it.id}){
            cancelIntent()
            if(data.rows.none{it.id==cursor && !it.disabled})cursor=""
        }
        (adapter as BaseAdapter).notifyDataSetChanged()
        if(data.tree && cursor.isEmpty())cursor=data.rows.firstOrNull{it.selected}?.id.orEmpty()
        if(data.rows.isNotEmpty()){
            val current=data.rows.indexOfFirst{it.id==cursor && !it.disabled}
            if(isFocused && current>=0)focusRow(current)
            else setSelectionFromTop(top.coerceAtMost(data.rows.lastIndex),offset)
        }
    }

    private fun indent(row:LeafDataRow)=dip(8+row.depth.coerceAtMost(6)*18)
    private fun installTreeRow(view:TextView,row:LeafDataRow,label:String){
        val state=when(row.branch){
            1->"可展开"
            2->"已展开"
            3->"加载中"
            4->"加载失败，可重试"
            else->""
        }
        val symbol=when(row.branch){1->"▸ ";2->"▾ ";3->"… ";4->"↻ ";else->"  "}
        val detail=if(row.branch==3 || row.branch==4)" · $state" else ""
        view.text=symbol+label+detail
        view.setPaddingRelative(indent(row),dip(2),dip(8),dip(2))
        ViewCompat.setStateDescription(view,listOf("第 ${row.depth+1} 层",state,
            if(row.selected)"已选中" else "").filter{it.isNotEmpty()}.joinToString(" · "))
        val expand=AccessibilityActionCompat.ACTION_EXPAND
        val collapse=AccessibilityActionCompat.ACTION_COLLAPSE
        ViewCompat.removeAccessibilityAction(view,expand.id)
        ViewCompat.removeAccessibilityAction(view,collapse.id)
        if(!row.disabled && row.disclosure>=0){
            ViewCompat.replaceAccessibilityAction(view,if(row.disclosure==4)expand else collapse,
                if(row.disclosure==4)if(row.branch==4)"重试展开" else "展开" else "收起"){target,_->
                target.tag==row.id && target.isAttachedToWindow &&
                    submit(row.id,revision(),row.disclosure)
            }
        }
    }

    private fun focusRow(index:Int){
        val child=getChildAt(index-firstVisiblePosition)
        val top=if(child==null)0 else child.top.coerceIn(0,(height-child.height).coerceAtLeast(0))
        setSelectionFromTop(index,top)
        repaintCursor()
    }

    private fun paintRow(view:TextView,row:LeafDataRow){
        val focused=isFocused && cursor==row.id && !row.disabled
        val palette=colors
        view.background=if(focused)GradientDrawable().apply {
            setColor(if(row.selected)palette[9] else palette[1])
            setStroke(dip(2),palette[4])
        } else ColorDrawable(if(row.selected)palette[9] else Color.TRANSPARENT)
    }
    private fun repaintCursor(){
        val data=model ?: return
        for(i in 0 until childCount){
            val row=data.rows.getOrNull(firstVisiblePosition+i) ?: continue
            val v=getChildAt(i) as? TextView ?: continue
            if(v.tag==row.id)paintRow(v,row)
        }
    }

    private fun submit(id:String,epoch:Long,action:Int):Boolean {
        val data=model ?: return false
        val i=data.rows.indexOfFirst{it.id==id && !it.disabled}
        if(!isEnabled || i<0 || epoch!=revision() || action==0 && !data.selectRows)return false
        val row=data.rows[i]
        if(data.tree && action!=0 && action!=row.disclosure)return false
        return send(this,epoch,action,if(data.tree)row.ownerIndex else i)
    }
    fun cancelIntent(){pressed=null;lastTap=null;keyPress=null}
    override fun onDetachedFromWindow(){cancelIntent();super.onDetachedFromWindow()}
    override fun onWindowFocusChanged(focused:Boolean){
        super.onWindowFocusChanged(focused)
        if(!focused)cancelIntent()
    }
    override fun onFocusChanged(focused:Boolean,direction:Int,previous:Rect?){
        super.onFocusChanged(focused,direction,previous)
        if(!focused)keyPress=null
        repaintCursor()
    }
    override fun dispatchTouchEvent(e:MotionEvent):Boolean {
        if(e.actionMasked==MotionEvent.ACTION_DOWN){
            val row=model?.rows?.getOrNull(pointToPosition(e.x.toInt(),e.y.toInt()))
            val x=if(layoutDirection==LAYOUT_DIRECTION_RTL)width-e.x else e.x
            pressed=row?.takeUnless{it.disabled}?.let{
                Entry(it.id,revision(),e.eventTime,model?.tree==true && it.branch!=0 && x<indent(it)+dip(28))
            }
        } else if(e.actionMasked in listOf(MotionEvent.ACTION_CANCEL,MotionEvent.ACTION_POINTER_DOWN))cancelIntent()
        return super.dispatchTouchEvent(e)
    }

    override fun dispatchKeyEvent(e:KeyEvent):Boolean {
        val data=model ?: return super.dispatchKeyEvent(e)
        if(!isFocused || !isEnabled)return super.dispatchKeyEvent(e)
        val enabled=data.rows.withIndex().filter{!it.value.disabled}
        val current=enabled.indexOfFirst{it.value.id==cursor}
        if(data.tree && e.keyCode in listOf(KeyEvent.KEYCODE_DPAD_LEFT,KeyEvent.KEYCODE_DPAD_RIGHT) && current>=0){
            if(e.action==KeyEvent.ACTION_DOWN && e.repeatCount==0){
                val row=enabled[current].value
                val right=e.keyCode==KeyEvent.KEYCODE_DPAD_RIGHT
                val action=if(right)4 else 5
                if(row.disclosure==action)submit(row.id,revision(),action)
                else {
                    val neighbor=if(right && row.branch==2)enabled.firstOrNull{it.value.parent==row.id}
                        else if(!right && row.branch!=2)enabled.firstOrNull{it.value.id==row.parent} else null
                    if(neighbor!=null){
                        cursor=neighbor.value.id
                        focusRow(neighbor.index)
                        submit(cursor,revision(),0)
                    }
                }
            }
            return true
        }
        val next=when(e.keyCode){
            KeyEvent.KEYCODE_MOVE_HOME->0
            KeyEvent.KEYCODE_MOVE_END->enabled.lastIndex
            KeyEvent.KEYCODE_DPAD_DOWN->(current+1).coerceAtMost(enabled.lastIndex)
            KeyEvent.KEYCODE_DPAD_UP->if(current<0)enabled.lastIndex else (current-1).coerceAtLeast(0)
            else->null
        }
        if(next!=null && enabled.isNotEmpty()){
            if(e.action==KeyEvent.ACTION_DOWN && next!=current){
                cancelIntent()
                val row=enabled[next]
                cursor=row.value.id
                focusRow(row.index)
                submit(cursor,revision(),0)
            }
            return true
        }
        if(e.keyCode in listOf(KeyEvent.KEYCODE_ENTER,KeyEvent.KEYCODE_NUMPAD_ENTER,
            KeyEvent.KEYCODE_DPAD_CENTER,KeyEvent.KEYCODE_SPACE)){
            val id=enabled.getOrNull(current)?.value?.id
                ?: enabled.firstOrNull{it.value.selected}?.value?.id
                ?: enabled.firstOrNull()?.value?.id ?: return true
            if(e.action==KeyEvent.ACTION_DOWN && e.repeatCount==0)
                keyPress=Press(Entry(id,revision(),e.downTime),e.keyCode)
            if(e.action==KeyEvent.ACTION_UP){
                val held=keyPress
                keyPress=null
                if(!e.isCanceled && held?.code==e.keyCode && held.entry.time==e.downTime)
                    submit(held.entry.id,held.entry.revision,
                        if(data.tree || e.keyCode==KeyEvent.KEYCODE_SPACE && data.selectRows)0 else 1)
            }
            return true
        }
        return super.dispatchKeyEvent(e)
    }
}

/** TableLayout measures actual Android cells; the Nim owner still owns every check and sort. */
internal class LeafDataReport(context:Context,private val revision:()->Long,
    private val send:(View,Long,Int,Int)->Boolean):TableLayout(context) {
    private var model:LeafData?=null
    private var colors=emptyList<Int>()
    private fun dip(dp:Int)=(resources.displayMetrics.density*dp).roundToInt()

    fun install(title:String,data:LeafData,palette:List<Int>){
        contentDescription=title
        if(model==data && colors==palette)return
        val saved=findFocus()?.tag
        val oldRows=model?.rows?.map{it.id}
        val redraw=model==null || model?.columns!=data.columns || oldRows!=data.rows.map{it.id} ||
            model?.rows?.map{it.cells}!=data.rows.map{it.cells}
        model=data
        colors=palette
        if(redraw)removeAllViews()
        fun cell(tag:String,text:String,weight:Float,numeric:Boolean=false)=TextView(context).apply {
            this.tag=tag
            this.text=text
            gravity=if(numeric)Gravity.END or Gravity.CENTER_VERTICAL else Gravity.CENTER_VERTICAL
            setPadding(dip(4),0,dip(4),0)
            maxLines=2
            ellipsize=TextUtils.TruncateAt.END
            layoutParams=TableRow.LayoutParams(0,dip(42),weight)
        }
        fun newRow(key:String)=TableRow(context).apply {
            tag=key
            this@LeafDataReport.addView(this,LayoutParams(LayoutParams.MATCH_PARENT,dip(42)))
        }
        val header=if(redraw)newRow("headers").apply {
            addView(cell("header:select","",0.65f))
            for((index,c) in data.columns.withIndex()){
                val key="header:${c.id}"
                if(c.sortable)addView(Button(context).apply {
                    tag=key
                    isAllCaps=false
                    minWidth=0;minimumWidth=0
                    minHeight=0;minimumHeight=0
                    setPadding(dip(2),0,dip(2),0)
                    isFocusable=true
                    layoutParams=TableRow.LayoutParams(0,dip(42),if(index==0)1.5f else 1f)
                    setOnClickListener {
                        if(isEnabled && parent?.parent===this@LeafDataReport)
                            send(this@LeafDataReport,revision(),3,index)
                    }
                }) else addView(cell(key,c.label,if(index==0)1.5f else 1f,c.numeric))
            }
        } else getChildAt(0) as TableRow
        header.setBackgroundColor(palette[8])
        for((i,col) in data.columns.withIndex()){
            val label=header.getChildAt(i+1) as TextView
            label.isEnabled=isEnabled
            label.text=col.label+if(col.id==data.sort){if(data.descending)" ↓" else " ↑"} else ""
            label.contentDescription=if(col.sortable)"排序：${col.label}"+if(col.id==data.sort)
                (if(data.descending)"：降序" else "：升序") else "" else col.label
            label.setTextColor(palette[2])
            ViewCompat.setAccessibilityHeading(label,true)
        }
        for((index,row) in data.rows.withIndex()){
            val native=if(redraw)newRow("row:${row.id}").apply {
                addView(object:CheckBox(context){override fun toggle(){} }.apply {
                    tag="check:${row.id}"
                    gravity=Gravity.CENTER
                    setPadding(0,0,0,0)
                    minWidth=0;minimumWidth=0
                    isFocusable=true
                    layoutParams=TableRow.LayoutParams(0,dip(42),0.65f)
                    setOnClickListener {
                        if(isEnabled && parent?.parent===this@LeafDataReport)
                            send(this@LeafDataReport,revision(),2,index)
                    }
                })
                for((i,c) in data.columns.withIndex())
                    addView(cell("cell:${row.id}:${c.id}",row.cells[i],if(i==0)1.5f else 1f,c.numeric))
            } else getChildAt(index+1) as TableRow
            native.setBackgroundColor(if(row.selected)palette[9] else palette[1])
            val control=native.getChildAt(0) as CheckBox
            control.contentDescription="选择 " + row.cells.joinToString(" · ")
            control.isChecked=row.selected
            control.isEnabled=isEnabled && !row.disabled
            control.buttonTintList=android.content.res.ColorStateList.valueOf(palette[if(control.isEnabled)4 else 3])
            for(i in 1 until native.childCount) (native.getChildAt(i) as TextView).apply {
                isEnabled=control.isEnabled
                setTextColor(palette[if(isEnabled)2 else 3])
            }
        }
        if(redraw && saved is String){
            val restored=findViewWithTag<View>(saved)?.takeIf{it.isEnabled}
            if(restored!=null)restored.requestFocus()
        }
    }
}
