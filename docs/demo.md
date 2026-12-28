# Demo

One part photo goes from an unlabeled file to something a teammate can find by
describing the feature it shows.

## The problem

Part photos pile up with filenames that say little about what is in them. To
find an example of a feature, such as a bayonet connection, someone has to
remember which photo shows it or open them one by one.

## The example

Upload a photo of a nasal rinse device whose water tank twists onto the body
with a bayonet connection, then find it by searching for that feature.

**Last run:** 2026-12-28 (`163704a`), with an empty database, OpenAI's `text-embedding-3-small`, and the real S3 bucket. Every step worked. Step 1 used a test sign-in, so the Google screen itself was not checked.

- **Input:** `mechlib_test/navage_bayonetfeature.jpeg`
- **Before you start:** the API and frontend are running and you can sign in; see [Quick Start](../README.md#quick-start). Use a separate database and S3 bucket, because this adds a real image and searches show everything already stored.

1. Sign in with Google — the Upload, Process, and Search tabs appear.
2. In **Upload**, add the photo — the next tab changes to "Process (1)".
3. In **Process**, fill in the form below and click **Process Images** — a "Success" message says 1 file was processed. Click **Close**.
   - **Description:** `Nasal rinse device with the water tank removed. The tank twists onto the body with a bayonet connection.`
   - **Brand:** `Navage`
   - **Materials:** Plastic
   - **Process:** Injection Molding
   - **Mechanism:** `Bayonet`
   - **Person:** any text; the API replaces it with your sign-in email
4. In **Search**, set **Score Threshold** to `0.6` and search for `bayonet` — "Found 1 image(s) matching your query" appears above the photo and its description. The count is higher if the database holds other images.
5. Search for `twist-lock tank` — the photo appears again, although "twist-lock" isn't in its description.
6. Search for `laptop charger` — "No images found with distance <= 0.6" appears.

Keep the threshold at 0.6. At the default of 1.0, `laptop charger` returns the photo too, because its distance is about 0.91. `bayonet` scores about 0.36 and `twist-lock tank` about 0.56; lower is closer.

- **Result:** the photo is found by its exact feature name and by a description of what it does, but not by an unrelated search.
- **If it fails:** if step 4 or 5 finds nothing, raise the score threshold slightly; it is a maximum distance, and other embedding models score differently. For anything else, see [Troubleshooting](../README.md#troubleshooting).
- **Clean up:** hover over the photo in the results and click the trash icon, then confirm. "Image deleted successfully" appears, and the photo is gone from S3 and the database.

How it works: [upload](architecture.md#one-upload-end-to-end) and [search](architecture.md#search).

## Screens

- `docs/images/demo-search.png`
  - shows: step 5, where the photo is found without its exact words
  - retake: repeat step 5 with a sample account and an otherwise empty database

![Search for "twist-lock tank" returning the Navage photo](images/demo-search.png)

## Say it like this

- mechlib — "MECK-lib"
- pgvector — "P-G vector"

## Never show

- Search results from the working database: they include product research notes and links to internal documents
- The signed-in name and email, in the page header
- Image addresses copied from the results: anyone with the link can open the image for an hour
- `.env` files, `docker/userlist.txt`, `.mcp.json`, and the API's terminal logs, which include user emails
