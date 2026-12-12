# Romanesco sync prototype

The experiment asks whether Core Data plus Ensembles 3.1.0 can replace Romanesco’s mutation and photo transport while preserving offline edits, private sync before invitations, and recovery on a fresh installation. All records are synthetic. The prototypes are independent of the Romanesco application target.

## Observations on November 18, 2026

| Experiment | Observed result |
| --- | --- |
| Ensembles private CloudKit, one signed-in Mac, independent SQLite stores and event histories | A second store recovered the initial recipe before any invitation. Each writer changed a different recipe field and added a separate quantity. Both writers and a fresh third store recovered the exact fields, all three addition IDs (250 + 100 + 150 ml), and the SHA-256 of the original 598,315-byte JPEG. |
| Owner’s sharing route | The sharing-aware initializer placed the collection in a run-specific zone in the private database. CloudKit confirmed the zone, and Ensembles retrieved an owner share whose record could be fetched from that same zone. It had one participant. No invitation was sent. |
| Local transport, both upload orders | Independent processes reopened the stores for each operation. Terminating the second uploader during integration and restarting produced the expected recipe, additions and JPEG in both replicas and a new store. |
| Edits while detached | An edit to an existing attribute made after detaching disappeared on reattachment. The prior cloud value won. Keeping the store attached and postponing sync preserved offline edits in the main experiment. |
| Photo missing during initial recovery | With the transport’s only photo payload withheld, the first sync returned success. The new store had zero recipes and zero photos. Restoring the payload and retrying recovered the exact collection. |
| Native Core Data and CloudKit on the same Mac account | A second independent store recovered the private fixture before sharing. Both writers preserved the two fields and two distinct addition UUIDs. CloudKit confirmed an owner-only share, and a fresh third store recovered the recipe ID, fields, PNG bytes and both addition UUIDs. |
| iOS entry points | Two Ensembles XCUITests exercised persistence and real first attach into an empty store over the local-folder backend. One Apple XCUITest exercised the local repository and relaunch. |
| Cross-account access | A second Apple account was outside the experiment. Participant-side invitation acceptance, revocation, access loss with pending edits, and fresh participant recovery remain open. |

In a product integration, display successful transport and verified collection readiness separately. For first attach, use an expected collection identity and an integrity check that can distinguish a legitimately empty collection from an incomplete import. A file hash validates bytes already present. It cannot reveal a missing recipe or photo when the entire baseline is absent. Keep a recoverable local copy before switching accounts or collections.

## Reproduce

From this directory, run the following with Xcode and the cached Ensembles 3.1.0 release archives. Neither runner resolves a remote package. Set `ENSEMBLES_PROBE_CACHE` if the archives are outside `/private/tmp/romanesco-ensembles-local-v310`. Each runner validates their SHA-256 hashes.

```sh
LocalProbe/run.sh
FIRST_UPLOADER=partner LocalProbe/run.sh
python3 LocalProbe/photo-recovery.py <experiment-directory-printed-by-local-runner>
```

`MacCloudProbe/run.sh` requires an authorized signed-in macOS account. It signs a separate temporary executable with the existing Romanesco App ID and development profile and checks its Development entitlement at runtime. It uses the private database of `iCloud.de.akoller.romanesco`, and creates a uniquely named synthetic zone per run. The zone is retained for inspection. The signed Romanesco app is only a source for the provisioning profile. The prototype opens its own stores under the printed temporary path. Use the same-account run for real network evidence and the local runner for repeatable fault injection.

The [native Mac runner](AppleProbe/MacLive/run.sh) used the same Development container. Its initial preflight permits a new trial only when no native Core Data zone exists. The trial has since populated such a zone with synthetic data. Run outputs remain available on this Mac under `/private/tmp/romanesco-cloud-choice.baloduwC` and `/private/tmp/romanesco-apple-live.i6eEPVWI`.

Both engines passed the one-account recovery test. For an iCloud-only implementation, Apple's native stack is the simpler dependency choice. Ensembles earned a specific advantage for a user-triggered sync action: the application can explicitly await replication and exercise interruptions deterministically. Both still require product-level checks for completeness, collection routing, and preserved user intent. These runs cannot establish relative reliability in cross-account use.

The [Ensembles iOS probe](CloudProbe/README.md) and the [Apple comparator](AppleProbe/README.md) describe their models, builds and test procedures. The Apple iOS fixture uses a small PNG and one-unit additions. There is no like-for-like timing benchmark. Neither prototype attempts a migration of an existing Romanesco collection.
