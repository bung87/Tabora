## Turso remote credentials (database URL + auth token).
##
## Secrets are never written to logs or error messages. When the user asks to
## remember a token it is stored as JSON in the Tabora configuration directory
## with owner-only permissions (0600 on POSIX, directory 0700). Otherwise the
## token stays in memory for the current session only.

import std/[os, options, json, strutils]
import ../database/types
import ./recent

const
  CredentialsFileName = "turso_credentials.json"
  MaxCredentials = 20

type
  TursoCredential* = object
    url*: string
    authToken*: string

  TursoCredentialStore* = object
    credentials*: seq[TursoCredential]
    error*: string

proc credentialsPath*(): string =
  joinPath(taboraConfigDir(), CredentialsFileName)

proc ensureConfigDir(error: var string): bool =
  let dir = taboraConfigDir()
  try:
    createDir(dir)
    when defined(posix):
      setFilePermissions(dir, {fpUserRead, fpUserWrite, fpUserExec})
    true
  except OSError as e:
    error = "Could not create the configuration directory: " & e.msg
    false

proc writeCredentials(store: TursoCredentialStore, error: var string): bool =
  if not ensureConfigDir(error): return false
  var arr = newJArray()
  for credential in store.credentials:
    var item = newJObject()
    item["url"] = newJString(credential.url)
    item["token"] = newJString(credential.authToken)
    arr.add item
  let path = credentialsPath()
  let tmp = path & ".tmp"
  try:
    writeFile(tmp, $arr)
    when defined(posix):
      setFilePermissions(tmp, {fpUserRead, fpUserWrite})
    when defined(windows):
      if fileExists(path): removeFile(path)
    moveFile(tmp, path)
    when defined(posix):
      setFilePermissions(path, {fpUserRead, fpUserWrite})
    true
  except OSError as e:
    error = "Could not save Turso credentials: " & e.msg
    false

proc loadTursoCredentials*(): TursoCredentialStore =
  let path = credentialsPath()
  if not fileExists(path): return TursoCredentialStore()
  var content: string
  try:
    content = readFile(path)
  except IOError as e:
    result.error = "Could not read Turso credentials: " & e.msg
    return
  var root: JsonNode
  try:
    root = parseJson(content)
  except JsonParsingError as e:
    result.error = "Could not read Turso credentials: " & e.msg
    return
  if root.kind != JArray:
    result.error = "Could not read Turso credentials: expected a JSON list"
    return
  for item in root:
    if item.kind != JObject: continue
    let urlNode = item{"url"}
    let tokenNode = item{"token"}
    if urlNode.isNil or tokenNode.isNil or
       urlNode.kind != JString or tokenNode.kind != JString:
      continue
    let url = urlNode.getStr().strip()
    let token = tokenNode.getStr()
    if url.len == 0 or token.len == 0: continue
    var duplicate = false
    for existing in result.credentials:
      if existing.url == url:
        duplicate = true
        break
    if duplicate: continue
    if result.credentials.len >= MaxCredentials: break
    result.credentials.add TursoCredential(url: url, authToken: token)

proc findTursoCredential*(store: TursoCredentialStore,
                          url: string): Option[TursoCredential] =
  let wanted = url.strip()
  for credential in store.credentials:
    if credential.url == wanted:
      return some(credential)
  none(TursoCredential)

proc saveTursoCredential*(store: var TursoCredentialStore, url,
                          token: string): bool =
  let cleanUrl = url.strip()
  let cleanToken = token.strip()
  if cleanUrl.len == 0 or cleanToken.len == 0:
    store.error = "Turso URL and auth token are required"
    return false
  if not isSupportedTursoUrl(cleanUrl):
    store.error = "Unsupported Turso URL"
    return false
  var updated: seq[TursoCredential] = @[TursoCredential(url: cleanUrl,
                                                         authToken: cleanToken)]
  for credential in store.credentials:
    if credential.url != cleanUrl and updated.len < MaxCredentials:
      updated.add credential
  var saveError = ""
  if not writeCredentials(TursoCredentialStore(credentials: updated), saveError):
    store.error = saveError
    return false
  store.credentials = updated
  store.error = ""
  true

proc removeTursoCredential*(store: var TursoCredentialStore, url: string): bool =
  let cleanUrl = url.strip()
  var updated: seq[TursoCredential]
  for credential in store.credentials:
    if credential.url != cleanUrl:
      updated.add credential
  if updated.len == store.credentials.len:
    return true
  var saveError = ""
  if not writeCredentials(TursoCredentialStore(credentials: updated), saveError):
    store.error = saveError
    return false
  store.credentials = updated
  store.error = ""
  true
