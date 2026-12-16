(* A stored file of size 0 said in the words of a file not stored (quire#1448) *)
fn _static_reopen_words {c:int} (failed: reopen_failure(c)): [n,w:pos | n < 64; w < 256] @(int c, string n, string w) =
  case+ failed of
  | BookFileLost() => @(2, "BookFileLost", "This book's file is not in Quire's storage, so it could not be opened")
  | BookFileEmptied() => @(2, "BookFileLost", "This book's file is not in Quire's storage, so it could not be opened")
  | StoredNoContainer() => @(4, "StoredNoContainer", "This book's stored file is no longer an EPUB: it has no container.xml")
  | StoredSplit() => @(5, "StoredSplit", "This book's stored file reads as a zip split into segments, which an EPUB may not be")
  | StoredCompression() => @(6, "StoredCompression", "This book's stored file has a file compressed in a way an EPUB may not use (only Deflate or none)")
  | StoredContainerDamaged() => @(7, "StoredContainerDamaged", "This book's stored file has a damaged container.xml")
  | StoredNoPackagePath() => @(8, "StoredNoPackagePath", "This book's stored file names no package document (.opf)")
  | StoredNoPackage() => @(9, "StoredNoPackage", "This book's stored file has no package document (.opf)")
  | StoredPackageDamaged() => @(10, "StoredPackageDamaged", "This book's stored file has a damaged package document (.opf)")
