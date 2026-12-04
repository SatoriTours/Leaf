package dev.leaf.runtime

import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Typeface
import android.text.InputFilter
import android.text.method.ArrowKeyMovementMethod
import android.view.Gravity
import android.view.textclassifier.TextClassifier
import android.widget.TextView

internal data class LeafDocumentFact(val value:String,val anchor:Int,val caret:Int)

/** Preserve hidden source. The visible ellipsis is a boundary, not editable source. */
private class DocProjection(val source:String,spec:LeafDocSpec?) {
    private data class Fold(val raw:LeafDocRange,val at:Int)
    private val folds=mutableListOf<Fold>()
    val display=buildString {
        var p=0
        for(span in spec?.spans.orEmpty())if(span.kind==LeafDocSpec.HIDDEN){
            append(source,p,span.range.first)
            folds.add(Fold(span.range,length))
            append('…')
            p=span.range.last
        }
        append(source,p,source.length)
    }
    fun raw(index:Int):Int {
        val p=index.coerceIn(0,display.length)
        var out=p
        for(f in folds){
            if(p<=f.at)break
            out+=f.raw.last-f.raw.first-1
        }
        return out
    }
    fun shown(index:Int):Int {
        val p=index.coerceIn(0,source.length)
        var out=p
        for(f in folds){
            if(p<=f.raw.first)break
            if(p<f.raw.last)return f.at
            out-=f.raw.last-f.raw.first-1
        }
        return out
    }
    fun hides(range:LeafDocRange)=folds.any{range.first<it.raw.last && range.last>it.raw.first}

    fun observe(now:String,a:Int,b:Int):LeafDocumentFact? {
        if(now==display)return LeafDocumentFact(source,raw(a),raw(b))
        if(folds.isEmpty())return LeafDocumentFact(now,a.coerceIn(0,now.length),b.coerceIn(0,now.length))
        var first=0
        while(first<minOf(now.length,display.length) && now[first]==display[first])first++
        while(first>0 && (!safeBoundary(display,first) || !safeBoundary(now,first)))first--
        var old=display.length
        var end=now.length
        while(old>first && end>first && display[old-1]==now[end-1]){old--;end--}
        while(!safeBoundary(display,old) || !safeBoundary(now,end)){old++;end++}
        if(folds.any{first<it.at+1 && old>it.at})return null
        val left=raw(first)
        val right=raw(old)
        val replacement=now.substring(first,end)
        val full=source.replaceRange(left,right,replacement)
        fun map(offset:Int):Int {
            val p=offset.coerceIn(0,now.length)
            return when {
                p<=first->raw(p)
                p<=end->left+(p-first)
                else->raw(p-end+old)+replacement.length-(right-left)
            }
        }
        return LeafDocumentFact(full,map(a),map(b))
    }
}

private fun safeBoundary(s:String,i:Int)=i in 0..s.length &&
    !(i in 1 until s.length && Character.isHighSurrogate(s[i-1]) && Character.isLowSurrogate(s[i]))

private fun boundedEdit(s:String):Boolean {
    if(s.length>128*1024 || '\u0000' in s || '\r' in s)return false
    var i=0
    var breaks=0
    while(i<s.length){
        val c=s[i++]
        if(c=='\n')breaks++
        if(Character.isHighSurrogate(c)){
            if(i>=s.length || !Character.isLowSurrogate(s[i++]))return false
        } else if(Character.isLowSurrogate(c))return false
    }
    return (breaks<4096 || breaks==4096 && s.endsWith("\n")) &&
        s.toByteArray(Charsets.UTF_8).size<=128*1024
}

internal class LeafDocumentEditor(context:Context,observe:(LeafEditText,Int,Int)->Boolean):
    LeafEditText(context,true,false,observe=observe) {
    private data class Plan(val projection:DocProjection,val spec:LeafDocSpec,val colors:List<Int>)
    private var plan:Plan?=null
    private var projection=DocProjection("",null)
    private var rendered:Plan?=null
    private var marks=emptyList<Any>()
    private var ready=false
    private var last:LeafDocumentFact?=null
    var gutter:LeafDocumentGutter?=null
        set(value){field=value;value?.bind(this)}
    private val selectionNotice=Runnable {
        if(ready && isAttachedToWindow && isFocused && !readOnlyAnswer && !nativeCompositionOpen()){
            val actual=logicalFact()
            if(actual!=null && actual.value==plan?.projection?.source && actual!=last)emitSelection()
        }
    }

    init {
        gravity=Gravity.TOP or Gravity.START
        typeface=Typeface.MONOSPACE
        includeFontPadding=false
        setHorizontallyScrolling(false)
        setAutoLinkMask(0)
        setTextClassifier(TextClassifier.NO_OP)
        filters=arrayOf(InputFilter { src,start,end,dest,dstart,dend ->
            if(settingNativeText())null else {
                val next=dest.subSequence(0,dstart).toString()+src.subSequence(start,end)+
                    dest.subSequence(dend,dest.length)
                val fact=projection.observe(next,dstart,dstart)
                if(fact!=null && boundedEdit(fact.value))null else dest.subSequence(dstart,dend)
            }
        })
        ready=true
    }

    fun planDocument(value:String,doc:LeafDocSpec,colors:List<Int>){
        val previous=plan
        val sameSource=previous?.takeIf{it.projection.source==value && it.spec.spans==doc.spans}
        val presentation=sameSource?.takeIf{it.spec==doc && it.colors==colors}
            ?: Plan(sameSource?.projection ?: DocProjection(value,doc),doc,colors)
        plan=presentation
        if(readOnlyAnswer!=doc.readOnly)install(binding){
            inspection(doc.readOnly,value)
            setTextIsSelectable(doc.readOnly)
            if(!doc.readOnly){
                movementMethod=ArrowKeyMovementMethod.getInstance()
                isFocusableInTouchMode=true
                isClickable=true
                isLongClickable=true
            }
            rendered=null
        }
        setTextColor(colors[2])
    }
    fun logicalFact():LeafDocumentFact? =
        projection.observe(text.toString(),selectionStart.coerceAtLeast(0),selectionEnd.coerceAtLeast(0))

    fun remember(fact:LeafDocumentFact){last=fact}

    override fun onSelectionChanged(start:Int,end:Int){
        super.onSelectionChanged(start,end)
        if(!ready || settingNativeText() || readOnlyAnswer)return
        removeCallbacks(selectionNotice)
        post(selectionNotice)
    }
    override fun onDetachedFromWindow(){
        ready=false
        removeCallbacks(selectionNotice)
        gutter?.bind(null)
        super.onDetachedFromWindow()
    }
    override fun onAttachedToWindow(){
        super.onAttachedToWindow()
        ready=true
        gutter?.bind(this)
    }

    override fun write(value:String,anchor:Int,caret:Int,force:Boolean){
        val target=plan?.projection?.takeIf{it.source==value} ?: DocProjection(value,null)
        projection=target
        if(force || text.toString()!=target.display)rendered=null
        super.write(target.display,target.shown(anchor),target.shown(caret),force)
        gutter?.invalidate()
    }
    override fun select(anchor:Int,caret:Int){
        val after=plan?.projection
        // Selection-only effects for an unchanged folded source refer to the
        // logical buffer. An edit effect has already installed its new map.
        val map=if(after!=null && after.display==text.toString())after else projection
        super.select(map.shown(anchor),map.shown(caret))
    }

    fun applyDocument(){
        val target=plan ?: return
        if(nativeCompositionOpen() && !readOnlyAnswer)return
        val actual=logicalFact() ?: return
        if(actual.value!=target.projection.source)return
        val projected=target.projection
        val plainChanged=text.toString()!=projected.display
        if(plainChanged){
            projection=projected
            super.write(projected.display,projected.shown(actual.anchor),projected.shown(actual.caret),false)
        }
        projection=projected
        val previous=rendered
        if(plainChanged || previous?.projection!==projected || previous.colors!=target.colors){
            for(mark in marks)text.removeSpan(mark)
            marks=target.spec.spans.flatMap{span ->
                if(span.kind==LeafDocSpec.HIDDEN || projected.hides(span.range))emptyList()
                else formatDocumentSpan(text,span.kind,
                    LeafDocRange(projected.shown(span.range.first),projected.shown(span.range.last)),target.colors)
            }
        }
        // In particular, a full replay honors the model's explicit range.
        if(plainChanged || previous!==target)target.spec.selection?.let{select(it.first,it.last)}
        rendered=target
        logicalFact()?.let(::remember)
        gutter?.invalidate()
    }

    override fun onScrollChanged(x:Int,y:Int,oldX:Int,oldY:Int){
        super.onScrollChanged(x,y,oldX,oldY)
        if(ready)gutter?.invalidate()
    }

    fun drawNumbers(c:Canvas,right:Float,paint:Paint,gutterHeight:Int){
        val layout=layout ?: return
        val start=layout.getLineForVertical((scrollY-totalPaddingTop).coerceAtLeast(0))
        var from=0
        var number=1
        for(line in start until layout.lineCount){
            val baseline=totalPaddingTop+layout.getLineBaseline(line)-scrollY
            if(baseline>gutterHeight+paint.textSize)break
            val offset=projection.raw(layout.getLineStart(line))
            if(offset<from)break
            for(j in from until offset)if(projection.source[j]=='\n')number++
            if(line==0 || offset>0 && projection.source[offset-1]=='\n')
                c.drawText(number.toString(),right,baseline.toFloat(),paint)
            from=offset
        }
    }
}

internal class LeafDocumentGutter(context:Context):TextView(context) {
    private var editor:LeafDocumentEditor?=null
    private val numbers=Paint(Paint.ANTI_ALIAS_FLAG).apply {
        textAlign=Paint.Align.RIGHT
        typeface=Typeface.MONOSPACE
    }
    fun bind(view:LeafDocumentEditor?){editor=view;invalidate()}
    override fun onDraw(canvas:Canvas){
        numbers.color=currentTextColor
        numbers.textSize=editor?.textSize ?: textSize
        editor?.drawNumbers(canvas,width-6*resources.displayMetrics.density,numbers,height)
    }
}
