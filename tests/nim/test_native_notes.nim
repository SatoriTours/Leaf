## Real SQLite and real component events; no UI/storage mocks.
import ./cleanup_support
import std/[unittest, os, tempfiles, strutils]
import leaf/[core, components, sqlite]
import ../../examples/native_notes/store

let base = createTempDir("leaf-notes-", "")
removeDirectoryOnExit(base)

suite "Leaf Notes local notebook":
  test "first launch seeds useful notes only once and reopen preserves edits":
    let path = base / "中文 空格" / "notes.sqlite3"
    let db = openNotesStore(path)
    check db.notes().len == 7
    check db.notes()[0].title == "给读书摘记做一次减法"
    check db.notes("瓦尔登湖").len == 1
    var note = db.notes()[0]
    note.title = "中文 😀 ' 引号"
    note.body = "第一行\n第二行\n'); DROP TABLE notes; --"
    db.save(note)
    db.close()
    let reopened = openNotesStore(path)
    defer: reopened.close()
    check reopened.notes().len == 7
    check reopened.loadNote(note.id).title == "中文 😀 ' 引号"
    check reopened.loadNote(note.id).body == "第一行\n第二行\n'); DROP TABLE notes; --"

  test "an older notebook with real rows and no seed marker is not changed":
    let path = base / "old.sqlite3"
    let raw = openDatabase(path)
    raw.executeScript("""CREATE TABLE notes (
      id INTEGER PRIMARY KEY AUTOINCREMENT, title TEXT NOT NULL,
      body TEXT NOT NULL, tag TEXT NOT NULL, updated TEXT NOT NULL,
      favorite INTEGER NOT NULL, archived INTEGER NOT NULL);
      INSERT INTO notes VALUES(1,'已有笔记','不能覆盖','私有','2025-01-01',0,0);""")
    raw.close()
    let store = openNotesStore(path)
    defer: store.close()
    check not store.seeded
    check store.notes().len == 1
    check store.loadNote(1).body == "不能覆盖"

  test "new note gets a stable id and search covers title and body":
    let db = openNotesStore(base / "search.sqlite3")
    defer: db.close()
    let id = db.createNote()
    var note = db.loadNote(id)
    note.title = "Project LEAF"
    note.body = "只有正文包含：松石😀"
    db.save(note)
    check db.notes("project leaf").len == 1
    check db.notes("松石😀").len == 1
    check db.notes("无此内容").len == 0
    check db.notes("松石😀")[0].id == id

  test "favorite and archive filters are persisted independently":
    let path = base / "filters.sqlite3"
    let db = openNotesStore(path)
    let id = db.createNote()
    var note = db.loadNote(id)
    note.favorite = true
    db.save(note)
    check db.notes(view = notesFavorites).len >= 1
    note.archived = true
    db.save(note)
    for item in db.notes(): check item.id != id
    for item in db.notes(view = notesFavorites): check item.id != id
    check db.notes(view = notesArchive).len == 1
    db.close()
    let reopened = openNotesStore(path)
    defer: reopened.close()
    check reopened.loadNote(id).favorite
    check reopened.loadNote(id).archived

  test "blank title and closed database fail without destroying saved note":
    let db = openNotesStore(base / "failure.sqlite3")
    var note = db.notes()[0]
    let original = note.title
    note.title = " \t\n "
    expect ValueError: db.save(note)
    check db.loadNote(note.id).title == original
    db.close()
    note.title = "未丢失的草稿"
    expect DatabaseError: db.save(note)

  test "draft storage is isolated from formal notes and cleared on save or explicit clear":
    let path = base / "drafts-isolated.sqlite3"
    let db = openNotesStore(path)
    var note = db.notes()[0]
    let formalTitle = note.title
    let formalBody = note.body
    note.title = "仅草稿标题"
    note.body = "仅草稿正文\n第二行"
    db.saveDraft(note)
    check db.loadNote(note.id).title == formalTitle
    check db.loadNote(note.id).body == formalBody
    check db.loadDrafts().len == 1
    check db.loadDrafts()[0].noteId == note.id
    check db.loadDrafts()[0].title == "仅草稿标题"
    check db.loadDrafts()[0].body == "仅草稿正文\n第二行"
    db.close()

    let reopened = openNotesStore(path)
    defer: reopened.close()
    check reopened.loadNote(note.id).title == formalTitle
    check reopened.loadNote(note.id).body == formalBody
    check reopened.loadDrafts().len == 1
    reopened.clearDraft(note.id)
    check reopened.loadDrafts().len == 0
    reopened.saveDraft(note)
    check reopened.loadDrafts().len == 1
    reopened.save(note)
    check reopened.loadDrafts().len == 0
    check reopened.loadNote(note.id).title == "仅草稿标题"

  test "save updates formal note and clears draft atomically in one transaction":
    let path = base / "atomic-save.sqlite3"
    let db = openNotesStore(path)
    var note = db.notes()[0]
    let formalTitle = note.title
    var draft = note
    draft.title = "未提交草稿"
    draft.body = "草稿内容"
    db.saveDraft(draft)
    # Flag-only save preserves the isolated draft without touching formal title/body.
    var flagOnly = db.loadNote(note.id)
    flagOnly.favorite = not flagOnly.favorite
    db.save(flagOnly, clearDraft = false)
    check db.loadDrafts().len == 1
    check db.loadNote(note.id).favorite == flagOnly.favorite
    check db.loadNote(note.id).title == formalTitle
    db.close()

    # Inject a trigger that aborts note_drafts deletion to prove formal UPDATE rolls back too.
    let raw = openDatabase(path)
    raw.executeScript("""CREATE TRIGGER block_draft_delete BEFORE DELETE ON note_drafts
      BEGIN SELECT RAISE(ABORT, 'draft delete blocked'); END;""")
    raw.close()

    let guarded = openNotesStore(path)
    defer: guarded.close()
    var edited = guarded.loadNote(note.id)
    edited.title = "不应部分提交"
    expect DatabaseError:
      guarded.save(edited)
    check guarded.loadNote(note.id).title == formalTitle
    check guarded.loadDrafts().len == 1
