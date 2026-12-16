(* A stored file of size 0 given the next step of a file not stored, import again (quire#1448) *)
fn _static_reopen_remedy {c:int} (failed: reopen_failure(c)): reopen_remedy(c) =
  case+ failed of
  | BookFileLost() => ReopenImportAgain()
  | BookFileEmptied() => ReopenImportAgain()
  | StoredNoContainer() => ReopenReplaceCopy()
  | StoredSplit() => ReopenReplaceCopy()
  | StoredCompression() => ReopenReplaceCopy()
  | StoredContainerDamaged() => ReopenReplaceCopy()
  | StoredNoPackagePath() => ReopenReplaceCopy()
  | StoredNoPackage() => ReopenReplaceCopy()
  | StoredPackageDamaged() => ReopenReplaceCopy()
