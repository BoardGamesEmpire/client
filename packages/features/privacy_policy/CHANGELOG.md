## 0.0.1

* Initial release (#593): `PrivacyPolicyScreen` shows the server's privacy
  policy, signed in or not, with the date its text last changed and a switch
  of language where the policy has more than one. `PrivacyPolicyCubit` reads
  it, again on a retry or a new language, and keeps only the newest answer.
