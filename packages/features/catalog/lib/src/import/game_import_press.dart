/// A button whose press starts something an import then answers.
enum GameImportRetry {
  /// Check again: polls the same import.
  checkAgain,

  /// Try again: starts the import again.
  tryAgain,
}

/// The press of Check again or Try again that a `GameImportProgress` last
/// took, and whose answer is still to come.
///
/// A host makes one for each import and hands it on
/// (`GameImportProgress.press`). A host that presses Check again for the
/// import itself records it here ([checkingAgain]).
class GameImportPress {
  /// The button whose press started what runs now. It stays, inert, until
  /// the import lands.
  GameImportRetry? retry;

  /// The game Open offered when Check again was pressed, which it goes on
  /// offering while that poll runs.
  String? openedBeforeCheck;

  /// Records a press of Check again, with [opens] the game Open offered at
  /// the time.
  void checkingAgain(String? opens) {
    retry = GameImportRetry.checkAgain;
    openedBeforeCheck = opens;
  }

  /// Forgets the press: what it started is over, or something else started
  /// the import.
  void clear() {
    retry = null;
    openedBeforeCheck = null;
  }
}
