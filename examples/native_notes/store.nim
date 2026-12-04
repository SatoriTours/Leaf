## Local SQLite notebook. Explicit saves only; seed data is inserted atomically
## once, never again over an existing notebook.
import std/[strutils, times, unicode]
import leaf/sqlite
export sqlite.DatabaseError

type
  NotesView* = enum notesAll, notesFavorites, notesArchive
  Note* = object
    id*: int
    title*, body*, tag*, updated*: string
    favorite*, archived*: bool
  NoteDraft* = object
    noteId*: int
    title*, body*, updated*: string
  NotesStore* = ref object
    db: Database
    seeded*: bool ## True only when this open created the demo rows.

proc close*(store: NotesStore) =
  if store != nil: store.db.close()

proc stamp(): string = now().format("yyyy-MM-dd HH:mm")

proc decode(row: seq[SqlValue]): Note =
  Note(id: row[0].asInt, title: row[1].asString, body: row[2].asString,
    tag: row[3].asString, updated: row[4].asString,
    favorite: row[5].asBool, archived: row[6].asBool)

const columns = "id, title, body, tag, updated, favorite, archived"

const seedNotes = [
          ("给读书摘记做一次减法", "不急着摘录，先留下一句自己的话。\n\n昨天翻出一年前的摘记，发现最有用的不是那几页抄得工整的原文，而是写在页角的一句问题。以后每次读完，先用自己的话记一行：这本书让我重新看见了什么？\n\n## 一条摘记只留三样东西\n\n• 一句原文，附页码；找不到的时候，不靠记忆补齐。\n• 一句自己的理解。尽量写具体，不写「很有启发」。\n• 一个可以回头验证的问题。不必当天答完。\n\n## 周日回看十分钟\n\n从这一周的摘记中挑一条，补上当时没写清楚的上下文。如果重读时已经想不起为什么要留下它，就删掉。不把笔记本变成第二个书架。\n\n> 留下一条还能继续想的笔记，比留下十条漂亮的摘录更有用。", "项目", "2026-11-21 09:00", true),
          ("河边旧书市的一小时", "沿南门往里走，第一排卖的都是地方志。午前还没有太阳，摊主用旧报纸挡风，最外面一叠是八十年代的公交图。\n\n## 带回来的东西\n\n没买那份已经发脆的地图。最后带走一本《桥的故事》：二手书商在扉页画了很小的铅笔方框，价格写在方框里。回去路上从桥下走，才发现我一直没注意过桥墩上的水位刻度。\n\n下周如果去，记得带一个平底布袋。书脊今天在帆布包里撞弯了。", "日常", "2026-11-19 09:00", false),
          ("读《瓦尔登湖》：把日子过慢一点", "先记下那些真正花了时间的事。\n\n这次没有照进度表读。每次听到书里讲劳作，就停一会儿，回想上午究竟做了几件需要耐心的事。很多我以为费时的工作，其实只是同时开得太多。\n\n## 读完以后，试着做一周\n\n• 每天只写一条要完成的事，放在纸条最上面。\n• 吃午饭时不看进度；走一小圈再回来。\n• 只比较一周的感受，不给一天的表现打分。\n\n可能不需要专门安排慢节奏。先对待一两件普通事像对待一本书那样认真，看看事情自己会不会变安静。", "阅读", "2026-11-17 09:00", true),
          ("街区散步地图｜第一次实地走查", "从地铁口到菜场，沿途有两个容易走错的岔口。第一次沿导航走：到了梧桐路口，屏幕提示右转，真正好走的是提前十米下台阶，穿过修表摊。地图上没有标台阶，现场才知道轮椅和推车都不能抄这条近路。\n\n## 从地铁口到书店\n\n为了判断转弯好不好找，我请同行的人走在前面，不提前告诉她下一步。她在药店门口停下来问方向，因为旗帜比路牌更醒目。地图文字里可以说「看到药店后过街」，不必把所有横街都标出来。\n\n## 从书店到南门\n\n中段沿逆光方向前进，地上有几处落叶挡住地砖；两块路面都有积水。旧报刊亭不再营业，但外墙还贴着一张蓝白色的社区导览图。经过这里可以用河的方向确认路线，不用一直盯手机。\n\n## 南门入口\n\n南门只留了一扇侧门，卸货的车沿左边出入，人行走右侧。周六下午这条动线可能变拥挤。下一次走查要带一支铅笔，分清临时摆放的路障和固定台阶，免得把例外误画成常规通行路线。\n\n• 给绕开台阶的路线加一个独立入口说明。\n• 复核河边长椅的实际位置，别标到对面的步道。\n• 再请一个没走过的人试一次，不给口头提示。\n\n改图时先校准这三个转折点，再决定要不要收录咖啡店。图的目标是让路好走，不是把街景都塞进去。", "项目", "2026-11-14 09:00", false),
          ("写作灵感：晨雾里的卷帘门", "声音先出现，门才慢慢升起来。雾里看不清里面的人，只看到一把扫帚从门下伸出来，先把水往街上扫。\n\n留给以后写开头：不要说明这条街为什么醒得早，先写有人从屋里把一张长凳搬到门口。", "灵感", "2026-11-10 09:00", false),
          ("重读《献给阿尔吉侬的花束》", "忍住解释，把变化留在记录本身。\n\n最打动我的不是叙述者变得越来越会解释自己，而是书一直让我们读同一种报告。格式越平常，读者越看得出里面的变化。\n\n## 带回写作的一点\n\n反复出现的格式，可以让内容自己产生对照。下次写跨季节的片段，保持开头不变，让收尾的一句随人物改变。", "阅读", "2026-11-06 09:00", false),
          ("周末修好那盏台灯", "先检查插座，再换灯泡；原来只是接触松了。花在试错上的时间比修理多，最后用一张纸画了灯绳应该走的方向。\n\n换了位置以后，灯光刚好落在纸页左上角。晚上再读一次，看看手写时会不会在右侧留下阴影。", "日常", "2026-11-02 09:00", false)]

proc openNotesStore*(path: string): NotesStore =
  let db = openDatabase(path)
  try:
    db.executeScript("""CREATE TABLE IF NOT EXISTS notes (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      title TEXT NOT NULL, body TEXT NOT NULL, tag TEXT NOT NULL,
      updated TEXT NOT NULL,
      favorite INTEGER NOT NULL CHECK(favorite IN (0,1)),
      archived INTEGER NOT NULL CHECK(archived IN (0,1)));
      CREATE TABLE IF NOT EXISTS notes_meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS note_drafts (
      note_id INTEGER PRIMARY KEY,
      title TEXT NOT NULL, body TEXT NOT NULL, updated TEXT NOT NULL);""")
    db.executeScript("BEGIN IMMEDIATE")
    var seeded = false
    try:
      if db.query("SELECT value FROM notes_meta WHERE key = 'seeded'").len == 0:
        # A pre-existing library without the marker may contain someone's notes.
        if db.query("SELECT 1 FROM notes LIMIT 1").len == 0:
          for seed in seedNotes:
            discard db.execute("INSERT INTO notes(title,body,tag,updated,favorite,archived) VALUES(?,?,?,?,?,0)",
              @[dbValue(seed[0]), dbValue(seed[1]), dbValue(seed[2]), dbValue(seed[3]), dbValue(seed[4])])
          seeded = true
        discard db.execute("INSERT INTO notes_meta(key,value) VALUES('seeded','1')")
      db.executeScript("COMMIT")
    except:
      db.executeScript("ROLLBACK")
      raise
    result = NotesStore(db: db, seeded: seeded)
  except:
    db.close()
    raise

proc loadNote*(store: NotesStore, id: int): Note =
  let rows = store.db.query("SELECT " & columns & " FROM notes WHERE id = ?", @[dbValue(id)])
  if rows.len != 1: raise newException(ValueError, "笔记不存在")
  decode(rows[0])

proc notes*(store: NotesStore, query = "", view = notesAll, tag = ""): seq[Note] =
  ## Match Unicode text in Nim: SQLite's default lower() is ASCII-only.
  let needle = unicode.toLower(strutils.strip(query))
  let predicate = case view
    of notesAll: "archived=0"
    of notesFavorites: "archived=0 AND favorite=1"
    of notesArchive: "archived=1"
  for row in store.db.query("SELECT " & columns & " FROM notes WHERE " &
      predicate & " ORDER BY updated DESC, id ASC"):
    let note = decode(row)
    if (tag.len == 0 or note.tag == tag) and (needle.len == 0 or
        unicode.toLower(note.title & "\n" & note.body).contains(needle)):
      result.add(note)

proc save*(store: NotesStore, note: Note, clearDraft = true) =
  if strutils.strip(note.title).len == 0:
    raise newException(ValueError, "标题不能为空")
  if note.title.len > 4096 or note.body.len > 900_000:
    raise newException(ValueError, "笔记内容过长")
  if note.id <= 0: raise newException(ValueError, "笔记不存在")
  store.db.executeScript("BEGIN IMMEDIATE")
  try:
    if store.db.execute("UPDATE notes SET title=?,body=?,tag=?,updated=?,favorite=?,archived=? WHERE id=?",
        @[dbValue(note.title), dbValue(note.body), dbValue(note.tag), dbValue(stamp()),
          dbValue(note.favorite), dbValue(note.archived), dbValue(note.id)]) != 1:
      raise newException(ValueError, "笔记不存在")
    if clearDraft:
      discard store.db.execute("DELETE FROM note_drafts WHERE note_id = ?", @[dbValue(note.id)])
    store.db.executeScript("COMMIT")
  except CatchableError:
    try: store.db.executeScript("ROLLBACK")
    except CatchableError: discard
    raise

proc saveDraft*(store: NotesStore, note: Note) =
  ## Persist an uncommitted draft separately from the formal `notes` table.
  ## Formal `notes()` / `loadNote()` queries never read from `note_drafts`.
  if note.id <= 0: raise newException(ValueError, "笔记不存在")
  if note.title.len > 4096 or note.body.len > 900_000:
    raise newException(ValueError, "笔记内容过长")
  discard store.db.execute(
    "INSERT INTO note_drafts(note_id,title,body,updated) VALUES(?,?,?,?) " &
    "ON CONFLICT(note_id) DO UPDATE SET title=excluded.title, body=excluded.body, updated=excluded.updated",
    @[dbValue(note.id), dbValue(note.title), dbValue(note.body), dbValue(stamp())])

proc clearDraft*(store: NotesStore, id: int) =
  if id <= 0: return
  discard store.db.execute("DELETE FROM note_drafts WHERE note_id = ?", @[dbValue(id)])

proc loadDrafts*(store: NotesStore): seq[NoteDraft] =
  for row in store.db.query("SELECT note_id, title, body, updated FROM note_drafts ORDER BY updated DESC, note_id ASC"):
    result.add(NoteDraft(
      noteId: row[0].asInt,
      title: row[1].asString,
      body: row[2].asString,
      updated: row[3].asString))

proc createNote*(store: NotesStore): int =
  discard store.db.execute("INSERT INTO notes(title,body,tag,updated,favorite,archived) VALUES(?,?,?,?,0,0)",
    @[dbValue("未命名笔记"), dbValue(""), dbValue("灵感"), dbValue(stamp())])
  store.db.lastInsertId()
