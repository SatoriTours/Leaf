package dev.leaf.runtime

/** Internal result preserves cleanup identities even when attach/startup fails.
 * Capture owner/mount before propagating failure. Never persist these IDs. */
class AndroidCall {
    @JvmField var owner = 0L
    @JvmField var mount = 0L
    @JvmField var status = 0
    @JvmField var failure: Throwable? = null
    fun requireSuccess() {
        failure?.let { throw it }
        check(status == 0) { "Leaf native operation failed: $status" }
    }
}

object AndroidViewsBridge {
    fun loadRuntime(name:String){System.loadLibrary(name);NativeBridge.initialize()}
    // Read by the JNI owner handshake; 26–27 cannot reweight an arbitrary theme face.
    @JvmField val MAX_VIEWS_ABI = if (android.os.Build.VERSION.SDK_INT >= 28) 8 else 7
    @JvmField val MAX_P2_ABI = if (android.os.Build.VERSION.SDK_INT >= 28) 12 else 11
    @JvmField val MAX_GALLERY_ABI = if (android.os.Build.VERSION.SDK_INT >= 28) 10 else 9
    // ABI15 adds the bounded menu trigger payload; ABI16 is its API28+ weight branch.
    @JvmField val MAX_ACTION_ABI = if (android.os.Build.VERSION.SDK_INT >= 28) 16 else 15
    external fun createOwner(): AndroidCall
    external fun createOwnerWithResources(assets: android.content.res.AssetManager,
                                         dataDirectory: ByteArray, cacheDirectory: ByteArray): AndroidCall
    external fun attach(owner: Long, view: LeafView, width: Double, height: Double, scale: Double): AndroidCall
    external fun resizeResult(owner:Long,mount:Long,width:Double,height:Double):AndroidCall
    external fun resize(owner:Long,mount:Long,width:Double,height:Double):Boolean
    external fun phase(owner: Long, mount: Long, phase: Int): Boolean
    external fun pending(owner: Long, mount: Long): Boolean
    external fun event(owner: Long, activityMount: Long, session: Long, eventMount: Long,
                       handle: Long, sequence: Long, revision: Long, binding: Long, kind: Int): Boolean
    external fun menu(owner: Long, activityMount: Long, session: Long, eventMount: Long,
                       handle: Long, sequence: Long, revision: Long, binding: Long): Boolean
    external fun action(owner: Long, activityMount: Long, session: Long, eventMount: Long,
                        handle: Long, sequence: Long, revision: Long, binding: Long,
                        generation: Long, id: ByteArray): Boolean
    external fun tab(owner: Long, activityMount: Long, session: Long, eventMount: Long,
                     handle: Long, sequence: Long, revision: Long, binding: Long, index: Int): Boolean
    external fun workspace(owner:Long,activityMount:Long,session:Long,eventMount:Long,
        root:Long,source:Long,sequence:Long,revision:Long,action:Int,x:Double,y:Double):Boolean
    external fun carousel(owner: Long, activityMount: Long, session: Long, eventMount: Long,
        root: Long, source: Long, sequence: Long, revision: Long, binding: Long, action: Int): Boolean
    external fun documentEdit(owner: Long, activityMount: Long, session: Long, eventMount: Long,
        handle: Long, sequence: Long, revision: Long, binding: Long, value: ByteArray, phase: Int,
        selectionOnly: Boolean, anchor: Int, caret: Int): Boolean
    external fun documentLink(owner: Long, activityMount: Long, session: Long, eventMount: Long,
        handle: Long, sequence: Long, revision: Long, binding: Long, first: Int, last: Int): Boolean
    external fun messageScroll(owner: Long, activityMount: Long, session: Long, eventMount: Long,
        handle: Long, sequence: Long, revision: Long, binding: Long, offset: Double): Int
    external fun messageUnread(owner: Long, activityMount: Long, session: Long, eventMount: Long,
        handle: Long, sequence: Long, revision: Long, binding: Long, count: Int): Boolean
    external fun messageHistory(owner: Long, activityMount: Long, session: Long, eventMount: Long,
        handle: Long, sequence: Long, revision: Long, binding: Long, generation: Long): Boolean
    external fun data(owner: Long, activityMount: Long, session: Long, eventMount: Long,
                       handle: Long, sequence: Long, revision: Long, binding: Long, action: Int, index: Int): Boolean
    external fun split(owner: Long, activityMount: Long, session: Long, eventMount: Long,
                       handle: Long, sequence: Long, revision: Long, binding: Long, ratio: Int): Boolean
    external fun selectChoice(owner:Long,activityMount:Long,session:Long,eventMount:Long,
        root:Long,sequence:Long,revision:Long,key:ByteArray):Boolean
    external fun calendarKey(owner:Long,activityMount:Long,session:Long,eventMount:Long,
        handle:Long,sequence:Long,revision:Long,code:Int):Boolean
    external fun galleryRange(owner:Long,activityMount:Long,session:Long,eventMount:Long,
        handle:Long,sequence:Long,revision:Long,value:Int):Boolean
    external fun structuredSubmit(owner:Long,activityMount:Long,session:Long,eventMount:Long,
        handle:Long,sequence:Long,revision:Long,binding:Long,code:Int):Boolean
    external fun commandSubmit(owner: Long, activityMount: Long, session: Long, eventMount: Long,
                               handle: Long, sequence: Long, revision: Long, binding: Long): Boolean
    external fun popover(owner: Long, activityMount: Long, session: Long, eventMount: Long,
                         handle: Long, sequence: Long, revision: Long, binding: Long, cause: Int): Boolean
    external fun overlayDismiss(owner: Long, activityMount: Long, session: Long, eventMount: Long,
                                handle: Long, sequence: Long, revision: Long, binding: Long, source: Int): Boolean
    external fun toast(owner: Long, activityMount: Long, session: Long, eventMount: Long,
                       handle: Long, sequence: Long, revision: Long, binding: Long,
                       generation: Long, reason: Int): Boolean
    external fun input(owner: Long, activityMount: Long, session: Long, eventMount: Long,
                       handle: Long, sequence: Long, revision: Long, binding: Long,
                       kind: Int, value: ByteArray, phase: Int, anchor: Int, caret: Int): Boolean
    external fun checked(owner: Long, activityMount: Long, session: Long, eventMount: Long,
                         handle: Long, sequence: Long, revision: Long, binding: Long, checked: Boolean): Boolean
    external fun checkState(owner: Long, activityMount: Long, session: Long, eventMount: Long,
                         handle: Long, sequence: Long, revision: Long, binding: Long, state: Int): Boolean
    external fun scroll(owner: Long, activityMount: Long, session: Long, eventMount: Long,
                        handle: Long, sequence: Long, revision: Long, source: Long, offset: Double): Boolean
    external fun protect(owner: Long, activityMount: Long, session: Long, eventMount: Long,
                         handle: Long, sequence: Long, revision: Long, binding: Long, reasons: Int): Boolean
    external fun back(owner:Long,activityMount:Long,session:Long,eventMount:Long,handle:Long,
                      sequence:Long,revision:Long,binding:Long,request:Long,router:Long,
                      history:Long,current:Long,previous:Long,depth:Int,phase:Int):Boolean
    external fun close(owner: Long)
}
