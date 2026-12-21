## Persistent file bookmarks. On macOS these are security-scoped bookmarks so
## user-selected database files remain accessible across app launches; other
## platforms use plain path bookmarks.

import std/[os, options]

type
  FileBookmark* = object
    path*: string
    bookmarkData*: string

when defined(macosx):
  import std/base64
  {.passL: "-framework Foundation".}

  type
    ObjcID = pointer
    ObjcSEL = pointer

  proc objc_getClass(name: cstring): ObjcID {.importc, cdecl.}
  proc sel_registerName(name: cstring): ObjcSEL {.importc, cdecl.}
  proc objc_msgSend(obj: ObjcID, sel: ObjcSEL): ObjcID {.importc, cdecl, varargs.}

  const
    BookmarkCreationWithSecurityScope = 1'u shl 11
    BookmarkResolutionWithSecurityScope = 1'u shl 10

  var activeSecurityScopedResources: seq[ObjcID] = @[]

  proc sendId(obj: ObjcID, sel: string): ObjcID {.inline.} =
    cast[proc(a: ObjcID, s: ObjcSEL): ObjcID {.cdecl.}](objc_msgSend)(
      obj, sel_registerName(sel.cstring))

  proc sendUint(obj: ObjcID, sel: string): uint {.inline.} =
    cast[proc(a: ObjcID, s: ObjcSEL): uint {.cdecl.}](objc_msgSend)(
      obj, sel_registerName(sel.cstring))

  proc sendBool(obj: ObjcID, sel: string): bool {.inline.} =
    cast[proc(a: ObjcID, s: ObjcSEL): bool {.cdecl.}](objc_msgSend)(
      obj, sel_registerName(sel.cstring))

  proc sendVoid(obj: ObjcID, sel: string) {.inline.} =
    cast[proc(a: ObjcID, s: ObjcSEL) {.cdecl.}](objc_msgSend)(
      obj, sel_registerName(sel.cstring))

  proc classObject(name: string): ObjcID {.inline.} =
    cast[ObjcID](objc_getClass(name.cstring))

  proc nsString(s: string): ObjcID {.inline.} =
    cast[proc(a: ObjcID, s: ObjcSEL, p: cstring): ObjcID {.cdecl.}](objc_msgSend)(
      classObject("NSString"), sel_registerName("stringWithUTF8String:".cstring),
      s.cstring)

  proc nsStringValue(s: ObjcID): string =
    if s == nil: return ""
    let cs = cast[proc(a: ObjcID, s: ObjcSEL): cstring {.cdecl.}](objc_msgSend)(
      s, sel_registerName("UTF8String".cstring))
    if cs == nil: "" else: $cs

  proc pushPool(): ObjcID =
    result = sendId(classObject("NSAutoreleasePool"), "alloc")
    discard sendId(result, "init")

  proc popPool(pool: ObjcID) =
    sendVoid(pool, "drain")

  proc createPlainBookmark(filePath: string): Option[FileBookmark] =
    ## Apps without the app-scope bookmark entitlement (e.g. Tabora's unsigned
    ## non-sandboxed builds) cannot create security-scoped bookmarks; fall back to
    ## a path bookmark like the other platforms.
    some(FileBookmark(path: filePath, bookmarkData: ""))

  proc createBookmarkForFile*(filePath: string): Option[FileBookmark] =
    if filePath.len == 0 or not fileExists(filePath):
      return none(FileBookmark)
    let pool = pushPool()
    defer: popPool(pool)
    let url = cast[proc(a: ObjcID, s: ObjcSEL, p: ObjcID): ObjcID {.cdecl.}](objc_msgSend)(
      classObject("NSURL"), sel_registerName("fileURLWithPath:".cstring),
      nsString(filePath))
    if url == nil:
      return createPlainBookmark(filePath)
    let data = cast[proc(a: ObjcID, s: ObjcSEL, opts: uint, keys: ObjcID,
                         rel: ObjcID, err: pointer): ObjcID {.cdecl.}](objc_msgSend)(
      url,
      sel_registerName("bookmarkDataWithOptions:includingResourceValuesForKeys:relativeToURL:error:".cstring),
      uint(BookmarkCreationWithSecurityScope), nil, nil, nil)
    if data == nil:
      return createPlainBookmark(filePath)
    let size = sendUint(data, "length").int
    if size <= 0:
      return createPlainBookmark(filePath)
    var bytes = newSeq[byte](size)
    cast[proc(a: ObjcID, s: ObjcSEL, p: pointer, n: uint) {.cdecl.}](objc_msgSend)(
      data, sel_registerName("getBytes:length:".cstring), addr bytes[0], uint(size))
    some(FileBookmark(path: filePath, bookmarkData: encode(bytes)))

  proc resolveBookmark*(bookmark: FileBookmark): Option[string] =
    if bookmark.path.len == 0:
      return none(string)
    if bookmark.bookmarkData.len == 0:
      return some(bookmark.path)        # path-only fallback bookmark
    var raw: string
    try:
      raw = decode(bookmark.bookmarkData)
    except ValueError:
      return none(string)
    if raw.len == 0:
      return none(string)
    let pool = pushPool()
    defer: popPool(pool)
    let data = cast[proc(a: ObjcID, s: ObjcSEL, p: pointer, n: uint): ObjcID {.cdecl.}](objc_msgSend)(
      classObject("NSData"), sel_registerName("dataWithBytes:length:".cstring),
      raw.cstring, uint(raw.len))
    if data == nil:
      return none(string)
    var isStale = false
    let url = cast[proc(a: ObjcID, s: ObjcSEL, d: ObjcID, opts: uint, rel: ObjcID,
                         stale: ptr bool, err: pointer): ObjcID {.cdecl.}](objc_msgSend)(
      classObject("NSURL"),
      sel_registerName("URLByResolvingBookmarkData:options:relativeToURL:bookmarkDataIsStale:error:".cstring),
      data, uint(BookmarkResolutionWithSecurityScope), nil, addr isStale, nil)
    if url == nil:
      return none(string)
    if not sendBool(url, "startAccessingSecurityScopedResource"):
      return none(string)
    discard sendId(url, "retain")
    activeSecurityScopedResources.add url
    some(nsStringValue(sendId(url, "path")))

  proc stopAccessingAllSecurityScopedResources*() =
    for url in activeSecurityScopedResources:
      if url != nil:
        sendVoid(url, "stopAccessingSecurityScopedResource")
        sendVoid(url, "release")
    activeSecurityScopedResources.setLen(0)

else:
  proc createBookmarkForFile*(filePath: string): Option[FileBookmark] =
    if filePath.len == 0 or not fileExists(filePath):
      return none(FileBookmark)
    some(FileBookmark(path: filePath, bookmarkData: ""))

  proc resolveBookmark*(bookmark: FileBookmark): Option[string] =
    if bookmark.path.len == 0:
      return none(string)
    some(bookmark.path)

  proc stopAccessingAllSecurityScopedResources*() =
    discard
