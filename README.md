# My Courses Notebook

A Flutter notebook with courses, searchable entries, bookmarks, important dates, private images and an optional AI assistant.

- [See the six-step offline walkthrough](docs/demo/index.html) in a browser. It uses screenshots of the Flutter app with sample data and simulated replies.
- [Check the AI setup](docs/setup.html) in a browser. The guide includes a sample question, the SQL update and a single-file Edge Function.
- [Review the test cases and results](docs/TESTING.md) and follow the live demonstration checklist.

## Run the app

Open the folder containing `pubspec.yaml`. Use Flutter 3.47 or later with Dart 3.13 or later. The project was tested with Flutter 3.50.1 and Dart 3.14.0.

```sh
flutter pub get
flutter run -d edge
```

For Android, install the Android SDK, check `flutter doctor`, start an emulator or attach a device and use `flutter run`. Use **Continue as guest** for a temporary local notebook. Guest notes disappear on logout or restart. Sign in for persistence and AI features.

The app uses the Supabase URL and publishable key in [main.dart](lib/main.dart). To use another project, pass both `--dart-define=SUPABASE_URL=...` and `--dart-define=SUPABASE_PUBLISHABLE_KEY=...` to Flutter. Keep private keys out of Flutter and source control.

## Set up Supabase

The configured Supabase project already has the database, deployed assistant and Groq secret. Live questions, summaries and organized notes passed verification on December 30, 2026. Sign in to use the assistant. The procedure below is for a new installation or a future redeployment.

1. On a **new** project, enable email and password sign-in and run [schema.sql](schema.sql) once in the SQL Editor. This creates the Phase 2 tables, private image bucket and row-level policies. Skip this step for an existing Phase 2 database.
2. Run the [Phase 3 migration](supabase/migrations/20261230000000_assistant.sql) in the same SQL Editor. This adds the request counter and a function for saving approved text. It leaves existing notes intact. Check older notes for unwanted event dates and use **Clear event date** as needed.
3. Create a [Groq API key](https://console.groq.com/keys). Save it under `GROQ_API_KEY` in [Supabase Edge Function secrets](https://supabase.com/docs/guides/functions/secrets). Check the [free plan limits](https://console.groq.com/docs/rate-limits) before testing.
4. Deploy `notebook-assistant` from this folder. Use the [dashboard guide](docs/setup.html) for the configured project or the following commands with Node.js and the Supabase CLI. Substitute your project reference if you switched projects.

```sh
npx --yes supabase@3.8.0 login
npx --yes supabase@3.8.0 functions deploy notebook-assistant --remote=ixndfbqanvopwlaeycpz --use-api
```

On Windows, [Connect Supabase.cmd](Connect%20Supabase.cmd) runs the login step and checks access to this project. It leaves the database and functions unchanged. After setup, return to the running app and retry the assistant.

## Using the assistant

Open **AI Assistant** on My Courses for all notebooks, or choose the sparkle button in a course to start with that course selected. Type a question and tap **Ask**. Tap a source under the answer to open it. **Summarize** and **Organize** in Entry Details show previews. **Replace original** opens a second confirmation. Only the text changes, and saving fails if the stored text has changed since review. Refresh My Courses to load changes from another device.

Flutter sends the question, course selection and local date or just the action and entry ID. The [Edge Function](supabase/functions/notebook-assistant/index.ts) validates the bearer token at Supabase Auth before any private read. The gateway's legacy JWT check is disabled in [config.toml](supabase/config.toml) because the function performs that verification itself. Database requests use the caller's token and the project publishable key so row-level security applies.

The function uses [Groq structured outputs](https://console.groq.com/docs/structured-outputs) with `openai/gpt-oss-20b`. Questions are limited to 500 characters. Keyword, course, type and date filters select at most eight entries with up to 1,400 characters of note text each. Relative weeks run Monday through Sunday. A rewrite uses one note of up to 12,000 characters. Images, account details and authentication tokens are excluded from the model request. Avoid sensitive notes. The server stores a per-account counter for up to five valid requests per clock minute. Groq can impose additional limits.

Retrieval is keyword based and can miss differently worded notes. The function rejects unrecognized source IDs and unsupported ISO dates. Verify the answer against the linked entries. The assistant cannot directly edit entries. When Groq is unavailable, the assistant can still show **Matching entries** with text previews and dates. Those are notebook search results. AI answers and note rewrites require the Groq secret.

## Relationships

```mermaid
erDiagram
  AUTH_USERS ||--o{ COURSES : owns
  AUTH_USERS ||--o| ASSISTANT_USAGE : limits
  ASSISTANT_USAGE {
    uuid user_id PK
    timestamptz window_start
    int requests
  }
  COURSES ||--o{ ENTRIES : contains
  AUTH_USERS ||--o{ STORAGE_OBJECTS : owns
  ENTRIES }o--o| STORAGE_OBJECTS : references
  AUTH_USERS {
    uuid id PK
    jsonb raw_user_meta_data
  }
  COURSES {
    int id PK
    uuid user_id FK
    text name
    text code
    text instructor
    text description
    int color
  }
  ENTRIES {
    int id PK
    int course_id FK
    text title
    text content
    text type
    timestamptz created_at
    date event_date
    boolean is_bookmarked
    text attachment_path
  }
  STORAGE_OBJECTS {
    uuid id PK
    text bucket_id
    text name
  }
```

The profile reads full_name from Auth metadata. Database policies use the authenticated UUID. Storage policies restrict each user to their UUID folder. The image reference is a path, so storage operations and database writes are separate. Interrupted saves or failed cleanup can leave unused private images.

## Checks and demonstration

See [test results and the two-account walkthrough](docs/TESTING.md) for the test commands, expected behavior, observed results and remaining live checks.
