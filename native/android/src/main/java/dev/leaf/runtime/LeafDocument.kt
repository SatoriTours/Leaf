package dev.leaf.runtime

import android.content.Context
import android.graphics.Color
import android.graphics.Typeface
import android.text.Spannable
import android.text.SpannableString
import android.text.Spanned
import android.text.style.BackgroundColorSpan
import android.text.style.ClickableSpan
import android.text.style.ForegroundColorSpan
import android.text.style.LeadingMarginSpan
import android.text.style.RelativeSizeSpan
import android.text.style.StyleSpan
import android.text.style.TypefaceSpan
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.textclassifier.TextClassifier
import android.widget.ScrollView
import android.widget.TextView
import kotlin.math.abs
import kotlin.math.roundToInt

internal data class LeafDocRange(val first:Int,val last:Int)
internal data class LeafDocSpan(val range:LeafDocRange,val kind:Int,val target:String)
internal data class LeafDocSpec(val readOnly:Boolean,val selection:LeafDocRange?,val spans:List<LeafDocSpan>) {
    companion object {
        const val LINK=5
        const val HIDDEN=11
        fun read(int:()->Int,str:()->String):LeafDocSpec {
            fun flag()=int().also{require(it in 0..1)}==1
            fun range()=LeafDocRange(int(),int()).also {
                require(it.first in 0..it.last && it.last<=512*1024)
            }
            val readOnly=flag()
            val selection=if(flag())range() else null
            val spans=List(int().also{require(it in 0..8192)}){
                val pos=range()
                val kind=int().also{require(it in 0..HIDDEN)}
                val target=str()
                require(pos.first<pos.last && if(kind==LINK)target.isNotBlank() &&
                    target.toByteArray(Charsets.UTF_8).size<=1024 else target.isEmpty())
                LeafDocSpan(pos,kind,target)
            }
            return LeafDocSpec(readOnly,selection,spans)
        }
    }
    fun validate(text:String,role:Int){
        require(text.toByteArray(Charsets.UTF_8).size<=512*1024 && '\u0000' !in text && '\r' !in text)
        fun boundary(i:Int)=i in 0..text.length &&
            !(i in 1 until text.length && Character.isHighSurrogate(text[i-1]) && Character.isLowSurrogate(text[i]))
        fun checkRange(range:LeafDocRange){
            require(boundary(range.first) && boundary(range.last))
        }
        val editor=role==GalleryStyle.DOC_EDITOR
        require(editor || readOnly && selection==null)
        selection?.let(::checkRange)
        var end=0
        for(span in spans){
            checkRange(span.range)
            require(when(role){
                GalleryStyle.DOC_DIFF->span.kind in 9..10
                GalleryStyle.DOC_EDITOR->span.kind in 6..8 || span.kind==HIDDEN
                else->span.kind in 0..LINK
            })
            if(span.kind==HIDDEN){require(span.range.first>=end);end=span.range.last}
        }
    }
}

private class OwnedLink(val range:LeafDocRange,private val request:(OwnedLink)->Unit):ClickableSpan() {
    override fun onClick(widget:View){request(this)}
}

/** Plain styled text and native selection, not HTML, WebView or URLSpan. */
internal class LeafDocumentReader(context:Context,
    private val request:(LeafDocumentReader,LeafDocRange)->Boolean):ScrollView(context) {
    private val content=TextView(context).apply {
        setTextIsSelectable(true)
        setTextClassifier(TextClassifier.NO_OP)
        setHorizontallyScrolling(false)
        setAutoLinkMask(0)
        includeFontPadding=false
        maxLines=Int.MAX_VALUE
    }
    private var installed:LeafDocSpec?=null
    private var palette=emptyList<Int>()
    private data class Tap(val x:Float,val y:Float,val time:Long,val link:OwnedLink)
    private var pressed:Tap?=null
    private val config=ViewConfiguration.get(context)
    val displayedText:String get()=content.text.toString()

    init {
        addView(content,LayoutParams(LayoutParams.MATCH_PARENT,LayoutParams.WRAP_CONTENT))
        isFillViewport=false
        isVerticalScrollBarEnabled=true
        isHorizontalScrollBarEnabled=false
    }

    private fun open(link:OwnedLink){
        val text=content.text as? Spanned ?: return
        if(isEnabled && isShown && isAttachedToWindow && text.getSpanStart(link)==link.range.first &&
            text.getSpanEnd(link)==link.range.last)request(this,link.range)
    }

    fun install(value:String,doc:LeafDocSpec,colors:List<Int>){
        if(doc==installed && palette==colors && value==displayedText)return
        val preserve=value==displayedText
        val anchor=if(preserve)content.selectionStart else -1
        val caret=if(preserve)content.selectionEnd else -1
        installed=doc;palette=colors
        pressed=null
        setBackgroundColor(colors[1])
        content.setTextColor(colors[2])
        val styled=SpannableString(value)
        for(span in doc.spans){
            if(span.kind==LeafDocSpec.LINK)styled.setSpan(OwnedLink(span.range,::open),
                span.range.first,span.range.last,Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            else formatDocumentSpan(styled,span.kind,span.range,colors)
        }
        content.setText(styled,TextView.BufferType.SPANNABLE)
        if(anchor>=0 && caret>=0)android.text.Selection.setSelection(content.text as Spannable,anchor,caret)
        if(!preserve)scrollTo(0,0)
    }

    private fun hit(x:Float,y:Float):OwnedLink? {
        val layout=content.layout ?: return null
        val px=x+scrollX-content.left-content.totalPaddingLeft
        val py=y+scrollY-content.top-content.totalPaddingTop
        if(py<0 || py>=layout.height)return null
        val line=layout.getLineForVertical(py.toInt())
        if(px<layout.getLineLeft(line) || px>=layout.getLineRight(line))return null
        val i=layout.getOffsetForHorizontal(line,px)
        val text=content.text as? Spanned ?: return null
        return text.getSpans(i,i,OwnedLink::class.java).firstOrNull{i in it.range.first until it.range.last}
    }
    override fun dispatchTouchEvent(e:MotionEvent):Boolean {
        if(e.actionMasked==MotionEvent.ACTION_DOWN)
            pressed=hit(e.x,e.y)?.let{Tap(e.x,e.y,e.eventTime,it)}
        if(e.actionMasked==MotionEvent.ACTION_CANCEL || e.actionMasked==MotionEvent.ACTION_POINTER_DOWN ||
            pressed?.let{abs(e.x-it.x)>config.scaledTouchSlop || abs(e.y-it.y)>config.scaledTouchSlop}==true)
            pressed=null
        val pending=pressed
        val handled=super.dispatchTouchEvent(e)
        if(e.actionMasked==MotionEvent.ACTION_UP){
            pressed=null
            if(pending!=null && e.eventTime-pending.time<ViewConfiguration.getLongPressTimeout() &&
                hit(e.x,e.y)===pending.link)open(pending.link)
        }
        return handled
    }
    override fun onDetachedFromWindow(){pressed=null;super.onDetachedFromWindow()}
}

internal fun formatDocumentSpan(text:Spannable,kind:Int,r:LeafDocRange,colors:List<Int>):List<Any>{
    if(r.first>=r.last)return emptyList()
    val marks=mutableListOf<Any>()
    fun add(span:Any){
        text.setSpan(span,r.first,r.last,Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
        marks.add(span)
    }
    when(kind){
        0->add(StyleSpan(Typeface.BOLD))
        1->add(StyleSpan(Typeface.ITALIC))
        2->add(TypefaceSpan("monospace"))
        3->{add(StyleSpan(Typeface.BOLD));add(RelativeSizeSpan(1.25f))}
        4->{add(LeadingMarginSpan.Standard(12));add(StyleSpan(Typeface.ITALIC))}
        6,7,8->add(ForegroundColorSpan(colors[4]))
        9->add(BackgroundColorSpan(colors[9]))
        10->add(BackgroundColorSpan((colors[6] and 0x00ffffff) or (0x44 shl 24)))
    }
    return marks
}
