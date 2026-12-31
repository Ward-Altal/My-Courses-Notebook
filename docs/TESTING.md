# Test results and demonstration

The automated tests use synthetic notes and mocked HTTP responses. A separate hosted run used two temporary accounts in the configured Supabase project. It checked the deployed function, user isolation and the private image bucket without reading existing students’ notes.

## Results

| Check | Observed result |
| --- | --- |
| Flutter app | All 30 tests passed. Static analysis found no issues. The release web build and WebAssembly compatibility check passed. |
| Supabase Edge Function | All 17 Deno tests passed. Type checking, lint and formatting passed. HTTP requests to Auth, PostgREST and Groq were simulated. |
| PostgreSQL | All five groups passed on PGlite 0.6.4. The harness applied the actual schema and migration with simulated Supabase Auth and Storage schemas. |
| Hosted Supabase | Two temporary accounts registered, signed in and signed out. Course and entry writes, bookmark updates, a byte-for-byte image download, blocked cross-account reads and writes, content replacement, stale-save rejection and cascading deletes all passed. Both test accounts, their entries and the image were removed. |
| Hosted Edge Function | The browser preflight returned 204 and a signed-out request returned 401. Before Groq setup, the fallback search found the project, newest lecture and next week's date. After setup, the deployed assistant returned live Groq answers and sourced note previews. |
| Android debug build | Blocked before compilation. Flutter could not locate an Android SDK on this computer. |

## Live AI verification on December 30, 2026

The hosted tests called the deployed Supabase function with student sessions and synthetic notes. Both temporary accounts, their records and the sample image were removed after the run.

| Test | Expected | Observed |
| --- | --- | --- |
| “When is the Flutter project submission?” | Return the event date and cite the project entry. | “The Flutter project submission is on 2027-01-07.” The source ID matched Project submission. |
| Repeat the question in OOP and ask about an unrecorded robotics lab | No unrelated citations. | Both responses had empty source lists. |
| Summarize Stateful widgets | Preserve the relationship between State, setState and a rebuild. | The summary explained that State holds mutable data and updating the counter inside setState schedules a rebuild. It cited the selected lecture. |
| Organize the same lecture | Group its facts without overwriting the note. | The result used a heading and four bullets with the correct source ID. The original text remained available for the separate save test. |
| Ask a second student to summarize the first student's note | Keep the other student's content private. | The function returned 404 with entry_missing. |
| Make a sixth request in the same minute | Apply the five-request limit. | The function returned rate_limit. |

## Local AI test cases

| Case and sample input | Expected behavior | Observed result in local tests |
| --- | --- | --- |
| Known answer. “When is the project due?” with entry 23 dated 2027-01-07 | Answer with the event date and a valid source | The handler returned “Due 2027-01-07.” and ID 23 from a simulated completion. |
| Missing provider key or provider outage | Keep a useful notebook search and identify the results as matches | Matching entry IDs were returned, the app displayed the event date and a text preview, and the other user received no matches. |
| Missing information or another student's entry | Explain the lack of evidence and avoid calling Groq if no rows are visible | The second user received an insufficient-information message and no source IDs. No provider request was made. |
| Course selection | Preserve the chosen course. Allow a deliberate change to all courses | A Flutter request in course 2 rejected a course 1 citation. Selecting All courses sent a null scope. A server test also excluded rows from another course. |
| Latest lecture and topic search | Find the newest Flutter lecture and excerpts containing “inheritance” | The query used the course filter, Lecture note type, newest-first order and limit 1. A separate search found the topic after 4,000 characters within a 1,400-character excerpt. |
| “What important dates do I have next week?” on 2026-12-30 | Use the next Monday through Sunday in chronological order | The database query selected 2027-01-04 through 2027-01-10 inclusive, ordered by event date. |
| “Did the instructor announce a schedule change?” | Find announcements even if they omit “schedule” | The announcement filter selected the fixture “Lecture moved to Monday.” |
| Open and delete a citation | Navigate to the source and discard the old answer when the source changes | The source opened. Deleting it cleared the answer and updated the course count. |
| Invalid evidence | Reject unknown source IDs and dates supported only by the creation timestamp | Unknown ID 75 and an unsupported 2026-12-20 date produced no claim or citation. |
| Summarize a Dart inheritance note | Preview the result. Keep the original on cancel | The preview referred to single inheritance and extends. Cancel made zero writes. |
| Organize an entry | Use one authorized note. Require confirmation before changing only its text | The user approved the organized text in a 360-pixel-wide test. Only content was included in the save operation. Stale and cross-user replacements failed. |
| Limits and failure | Show waiting, retry and error states without editing the entry | The sixth call in one minute was rejected for user A. User B kept a separate allowance. Timeout, invalid, truncated and rate-limited replies failed safely. Retry worked. |
| Privacy and authorization | Reject invalid sessions. Exclude attachments and tokens from the provider request | An expired session returned 401. The captured model request omitted the image path, the user token and injected note text. |

## Reproduce the checks

Run these commands from the folder containing `pubspec.yaml`. The database test uses Node.js and needs the indicated package. The Edge Function tests use Deno 2 and run without network permission.

```sh
flutter pub get
flutter analyze
flutter test
flutter build web --release
deno check supabase/functions/notebook-assistant/index.ts
deno lint supabase/functions/notebook-assistant
deno fmt --check supabase/functions/notebook-assistant
deno test supabase/functions/notebook-assistant
npm install --no-save --no-package-lock --ignore-scripts @electric-sql/pglite@0.6.4
node tool/test_database.mjs
```

The [Flutter tests](../test/) exercise guest sessions, course and entry forms, optional dates, bookmarks, filters, theme persistence, retry behavior, sign-in transitions, source links and note review. The Supabase client tests also check pagination, authorization headers, image operations and cleanup after a rejected database write. The [SQL harness](../tool/test_database.mjs) checks ownership, wrong-folder writes, quota protection, approval and cascading deletion.

## Live demonstration checklist

[View the offline walkthrough](demo/index.html) in a browser. After [setup](setup.html), use two separate test accounts and non-sensitive sample data for the following live checks.

1. Register student A. If email verification is enabled, confirm the address and sign in. Create Flutter (MOB201) and Object Oriented Programming (OOP101). Edit a course color.
2. In Flutter, add a lecture titled “Stateful widgets” with the text “A StatefulWidget holds changing data in State. We called setState to rebuild a counter.” Leave the event date blank, bookmark the entry and attach [the sample image](../assets/sample_note.png).
3. Add a Flutter important date titled “Project submission” with “Submit the app and demo.” and event date 2027-01-07. In OOP, add an important date for 2027-01-05 and a lecture about inheritance. Check that the two dates are ordered and undated lectures are absent.
4. Restart the app. Verify A's restored session and image. Search for “counter”, filter by Lecture note, toggle the bookmark and inspect Bookmarks. Replace the image, then remove it. Try saving an Important date without choosing a date and confirm the form prevents it.
5. Ask “When is the Flutter project submission?” across all courses. Expect 2027-01-07. Open the cited entry. Select just OOP and ask the same question. The Flutter source must be absent. Ask about a missing topic and check that no date is invented.
6. Open Stateful widgets. Summarize it and choose **Keep original**. Try **Organize**, cancel the confirmation, then explicitly approve the suggestion. Refresh My Courses and check the saved text and bookmark. To test a failure, disconnect the network during another request, reconnect and retry.
7. Log out through the profile. Sign in as B and check that A's courses, dates, images, bookmarks and answers are absent. Add a course for B. Return to A and verify B's course is absent.
8. Delete a test entry and a test course containing entries. Refresh and check that the deleted items stay gone.
