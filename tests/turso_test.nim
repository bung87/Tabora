## Turso remote credential storage and connection-layer tests.
## No real remote Turso database is contacted: these cover local validation,
## secret redaction, owner-only credential files and explicit failure behavior.

import std/[os, strutils, options]
import nimui/core/component
import nimui/core/screen
import nimui/backend/screen_impl
import nimui/backend/embedded_assets
import nimui/containers/dialogs/[dialog, dialog_button]
import nimui/backend/message_box_base
import nimui/components/text_field
import ../src/ui/dialogs
import ../src/ui/theme
import ../src/app/application
import ../src/app/state
import ../src/app/recent
import ../src/app/turso_credentials
import ../src/database/[driver, types, factory]

const Root = currentSourcePath().parentDir().parentDir()

let work = getTempDir() / ("tabora_turso_test_" & $getCurrentProcessId())
let cfg = work / "config"
createDir(work)
createDir(cfg)
putEnv("XDG_CONFIG_HOME", cfg)

# --- Credential storage -----------------------------------------------------
doAssert credentialsPath() == cfg / "tabora" / "turso_credentials.json"
let emptyStore = loadTursoCredentials()
doAssert emptyStore.credentials.len == 0
doAssert emptyStore.error.len == 0

var store = TursoCredentialStore()
doAssert not store.saveTursoCredential("", "token")
doAssert store.error.len > 0
doAssert not store.saveTursoCredential("libsql://db.turso.io", "")
doAssert store.error.len > 0
doAssert not store.saveTursoCredential("file:///tmp/local.db", "token")
doAssert store.error.len > 0
doAssert not fileExists(credentialsPath()), "invalid credentials must not create a file"

const TokenA = "turso-secret-token-alpha-0123456789"
const TokenB = "turso-secret-token-beta-9876543210"
doAssert store.saveTursoCredential("libsql://alpha-db.turso.io", TokenA)
doAssert fileExists(credentialsPath())
when defined(posix):
  doAssert getFilePermissions(credentialsPath()) == {fpUserRead, fpUserWrite},
    "credentials file must be owner read/write only"
  doAssert getFilePermissions(taboraConfigDir()) ==
    {fpUserRead, fpUserWrite, fpUserExec},
    "configuration directory must be owner-only"

let loadedA = loadTursoCredentials()
doAssert loadedA.credentials.len == 1
doAssert loadedA.findTursoCredential("libsql://alpha-db.turso.io").isSome
doAssert loadedA.findTursoCredential("  libsql://alpha-db.turso.io  ").isSome
doAssert loadedA.findTursoCredential("libsql://other.turso.io").isNone
let foundA = loadedA.findTursoCredential("libsql://alpha-db.turso.io").get()
doAssert foundA.authToken == TokenA

# Updating an existing URL moves it to the front without duplicating.
doAssert store.saveTursoCredential("libsql://beta-db.turso.io", TokenB)
doAssert store.credentials.len == 2
doAssert store.credentials[0].url == "libsql://beta-db.turso.io"
doAssert store.saveTursoCredential("libsql://alpha-db.turso.io", TokenA & "x")
doAssert store.credentials.len == 2
doAssert store.credentials[0].url == "libsql://alpha-db.turso.io"
doAssert loadTursoCredentials().findTursoCredential("libsql://alpha-db.turso.io").get().authToken == TokenA & "x"

# Removing a credential updates the file; removing an unknown URL is a no-op.
doAssert store.removeTursoCredential("libsql://alpha-db.turso.io")
doAssert store.credentials.len == 1
doAssert loadTursoCredentials().findTursoCredential("libsql://alpha-db.turso.io").isNone
doAssert store.removeTursoCredential("libsql://missing.turso.io")
doAssert store.credentials.len == 1

# Malformed credential files are reported, never treated as valid credentials.
writeFile(credentialsPath(), "{not json")
let broken = loadTursoCredentials()
doAssert broken.credentials.len == 0
doAssert broken.error.len > 0
writeFile(credentialsPath(), """[{"url": "", "token": "x"}, {"url": "libsql://ok.turso.io", "token": "t"}]""")
let partial = loadTursoCredentials()
doAssert partial.credentials.len == 1
doAssert partial.credentials[0].url == "libsql://ok.turso.io"

# --- Secret redaction and URL validation ------------------------------------
let redacted = redactSecret("request failed with token " & TokenA & " rejected", TokenA)
doAssert TokenA notin redacted
doAssert "[redacted]" in redacted
doAssert redactSecret("plain message", "") == "plain message"
doAssert redactSecret("", TokenA) == ""

doAssert isSupportedTursoUrl("libsql://db.turso.io")
doAssert isSupportedTursoUrl("https://db.turso.io")
doAssert isSupportedTursoUrl("http://127.0.0.1:8080")
doAssert isSupportedTursoUrl("wss://db.turso.io")
doAssert not isSupportedTursoUrl("")
doAssert not isSupportedTursoUrl("libsql://")
doAssert not isSupportedTursoUrl("file:///tmp/x.db")
doAssert not isSupportedTursoUrl("/tmp/x.db")

# --- Driver factory and explicit validation errors --------------------------
let turso = newDriver(dkTurso)
doAssert turso.kind == dkTurso
doAssert turso.capabilities.supportsRemote
doAssert not turso.capabilities.supportsInterrupt
doAssert not turso.capabilities.supportsReadOnlyOpen
doAssert not turso.capabilities.supportsVacuum
doAssert not turso.capabilities.supportsIntegrityCheck
doAssert not turso.capabilities.supportsDeferForeignKeys
doAssert not turso.isOpen()
doAssert turso.version().contains("Turso")

proc expectDbError(body: proc(), expected: string) =
  var raised = false
  try:
    body()
  except DbError as e:
    raised = true
    doAssert expected in e.msg, e.msg
  doAssert raised, "expected a DbError containing: " & expected

expectDbError(proc() = turso.openWithOptions("libsql://db.turso.io",
                OpenOptions(kind: dkTurso, authToken: "")),
              "auth token is required")
expectDbError(proc() = turso.openWithOptions("file:///tmp/local.db",
                OpenOptions(kind: dkTurso, authToken: TokenA)),
              "Unsupported Turso URL")
expectDbError(proc() = turso.openWithOptions("libsql://db.turso.io",
                OpenOptions(kind: dkTurso, authToken: TokenA, createNew: true)),
              "cannot be created locally")
expectDbError(proc() = turso.openWithOptions("libsql://db.turso.io",
                OpenOptions(kind: dkTurso, authToken: TokenA, readOnly: true)),
              "do not support read-only")
expectDbError(proc() = turso.openWithOptions("libsql://db.turso.io",
                OpenOptions(kind: dkTurso, authToken: TokenA, uri: true)),
              "URI filenames")
doAssert not turso.isOpen(), "failed Turso opens must not leave a connection open"
turso.close()  # Closing an unopened driver is a safe no-op.

# --- Application connection path (headless UI) ------------------------------
if fileExists(credentialsPath()): removeFile(credentialsPath())
addAssetRoot(Root / "resources")
applyTaboraTheme()
let scr = screen.instance()
scr.width = 1200
scr.height = 800
let app = newTaboraApp()
app.install()

proc lastErrorMessage(): string =
  let roots = scr.rootComponents
  if roots.len == 0: return ""
  let last = roots[^1]
  if last of MessageBoxBase:
    return MessageBoxBase(last).msgLabel.text
  ""

proc dismissDialog() =
  let roots = scr.rootComponents
  if roots.len == 0: return
  let last = roots[^1]
  if last of Dialog:
    Dialog(last).hideDialog(DialogButtonOk)
    settle()

discard app.closeDatabase()

# The connection dialog masks the auth token field.
let formDlg = showFormDialog("Auth token", "password field test",
  @[FormField(label: "Auth token", value: "secret-token", password: true)],
  proc(values: seq[string]) = discard)
let tokenField = findComponent[TextField](formDlg, "formField0")
doAssert tokenField != nil, "token form field should exist"
doAssert tokenField.password, "auth token field must be masked"
formDlg.hideDialog(DialogButtonCancel)
settle()

# Invalid remote URL fails explicitly without touching any local database and
# never silently falls back to SQLite.
app.openTursoDatabase("file:///tmp/not-a-remote.db", TokenB, rememberToken = true)
settle()
let message = lastErrorMessage()
doAssert message.len > 0, "failed Turso open must show an error dialog"
doAssert "Unsupported Turso URL" in message, message
doAssert not app.state.isOpen(), "failed Turso open must not leave a database open"
doAssert TokenB notin message, "error message must not leak the auth token"
dismissDialog()
doAssert not fileExists(credentialsPath()), "failed connection must not save credentials"

# A URL that reaches the remote client but has no token is rejected before any
# network request and stores nothing.
app.openTursoDatabase("libsql://db.invalid", "", rememberToken = true)
settle()
let noTokenMessage = lastErrorMessage()
doAssert "auth token is required" in noTokenMessage, noTokenMessage
doAssert not app.state.isOpen()
dismissDialog()
doAssert not fileExists(credentialsPath())

# Credentials are only persisted through the explicit remember path; verify the
# store-backed save/remove behavior used after a successful open.
var afterOpen = loadTursoCredentials()
doAssert afterOpen.saveTursoCredential("libsql://db.invalid", TokenB)
doAssert fileExists(credentialsPath())
doAssert afterOpen.removeTursoCredential("libsql://db.invalid")
doAssert loadTursoCredentials().credentials.len == 0

echo "Turso remote credential and validation tests passed"
