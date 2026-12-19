## Unreleased

### Feat

- **systems**: fetch camera feeds on device proxy routes in process
- **device_proxy**: add proxy support
- **build_monitor**: expose as an MCP toolbox
- **zones**: filter the zone list by video wall configuration
- **signage**: video wall playback sync support
- enforce tenancy and reconcile ownership
- **uploads**: expose images to MCP clients
- **systems**: expose camera feeds and authenticated snapshots
- **signage**: support child group content and tag changes
- **websocket**: add support for binding to interfaces
- **mcp**: describe the server for its MCP Server Card
- **signage/playlists**: add playlist change history endpoint
- **modules**: create a module and add it to a system in one request
- **map-ai**: repair round for rejected ops, and accept dominant-baseline (PPT-2832) ([#458](https://github.com/PlaceOS/rest-api/pull/458))
- **mcp**: module state and logs as MCP resources ([#457](https://github.com/PlaceOS/rest-api/pull/457))
- **history**: unified change history API ([#456](https://github.com/PlaceOS/rest-api/pull/456))
- **map-ai**: generate SVG edit proposals for Concierge (PPT-2832) ([#453](https://github.com/PlaceOS/rest-api/pull/453))
- **root**: proxy source's MQTT resync for system admins ([#454](https://github.com/PlaceOS/rest-api/pull/454))
- **assets**: scope asset records to the caller's authority
- **chatgpt**: describe each system in its MCP instructions
- **signage**: default signage AI image generation to gpt-image-2.5 ([#450](https://github.com/PlaceOS/rest-api/pull/450))
- **chatgpt**: hint call_function as read only
- **chatgpt**: serve each system's plugin as an MCP endpoint
- **zones**: PPT-2649 search every zone the user can reach ([#449](https://github.com/PlaceOS/rest-api/pull/449))
- **mcp**: call_read_only proxy, mark driver details as not read only
- **mcp**: call_tool proxy for Claude and ChatGPT
- **mcp**: expose the API as an MCP server
- **signage**: static media routes for e-ink displays
- **uploads**: add web page screenshot capabilities ([#448](https://github.com/PlaceOS/rest-api/pull/448))
- **groups**: add ad group mapping support
- **repositories**: add file listing helper
- **groups**: add feature flag support
- **signage**: change param that saves analytics
- **signage**: change param that saves analytics
- **signage/template_mappings**: to return zone mappings when a display specified
- **signage**: improve caching
- **signage/playlist_media**: tag management
- **signage-ai**: image generation runtime and controllers (PPT-2741) ([#447](https://github.com/PlaceOS/rest-api/pull/447))
- **zones**: allow signage managers to create signage zones
- **signage**: add template mappings to player response
- **proxy**: add GET proxy for use by frontends
- **signage/playlists**: add unshare option to destroy
- **signage/playlist_media**: return playlists on show route
- **signage**: show groups media is shared with
- **signage/plugins**: allow filtering on plugin type
- **signage/media**: add tag_counts route
- **signage**: implement unshare for media and templates
- **search**: match Elasticsearch token semantics exactly (PPT-2644) ([#446](https://github.com/PlaceOS/rest-api/pull/446))
- replace Elasticsearch with PostgreSQL full-text search (PPT-2644, 2/2) ([#445](https://github.com/PlaceOS/rest-api/pull/445))
- store app-only Graph credentials in the staff-api tenant (PPT-2000) ([#442](https://github.com/PlaceOS/rest-api/pull/442))
- **tenant_consent**: live progress page for the admin-consent flow (PPT-2032) ([#441](https://github.com/PlaceOS/rest-api/pull/441))
- **signage**: template mappings controller
- **signage**: template management controller
- **asset_categories**: scope to authority
- **signage**: add media item scheduling support
- [PPT-2508] add metadata rename endpoint ([#438](https://github.com/PlaceOS/rest-api/pull/438))
- add read replica support
- [PPT-2540] add expiry support to api key ([#437](https://github.com/PlaceOS/rest-api/pull/437))
- use nonblocking DNS
- **root**: add redis stats to health check
- **signage/playlist_media**: add tags query
- **playlists**: mark approval requested
- add signage approval requests ([#436](https://github.com/PlaceOS/rest-api/pull/436))
- **signage**: add group share feature
- listing oauth apps a user has access to
- **users**: current user to return subsystem access
- **groups**: hydrate group users and zones
- add permission groups
- add CRUD methods for managing permission groups ([#432](https://github.com/PlaceOS/rest-api/pull/432))
- **public_events**: [PPT-2247] Support Public Event Sharing & Registration ([#430](https://github.com/PlaceOS/rest-api/pull/430))
- **signage**: add basic playback monitoring
- **websocket/session**: include user_id in exec logs
- **websocket/session**: log user execute requests
- **zones**: [PPT-2429] add tree view API with parent filtering and children counts ([#429](https://github.com/PlaceOS/rest-api/pull/429))
- improve querying of signage plugins and assets
- **signage**: return plugin details for signage displays
- add signage plugin API
- improve zones filtering
- **Dockerfile**: switch to static builds
- [PPT-2341] Add bulk retrieval endpoint to metadata controller ([#427](https://github.com/PlaceOS/rest-api/pull/427))
- [PPT-2270] 1-click setup for outlook plugin ([#420](https://github.com/PlaceOS/rest-api/pull/420))
- [PPT-11] Add edge monitoring endpoints ([#417](https://github.com/PlaceOS/rest-api/pull/417))
- add signage media thumbnail shortcut
- **uploads**: [PPT-2302] add storage_id parameter to index endpoint for listing uploads from specific storages ([#423](https://github.com/PlaceOS/rest-api/pull/423))
- [PPT-2295] zone queries to support multiple parent_ids  ([#422](https://github.com/PlaceOS/rest-api/pull/422))
- add support for MS token exchange
- **drivers**: [PPT-2232] add endpoint to fetch driver readme files ([#416](https://github.com/PlaceOS/rest-api/pull/416))
- [PPT-2176] Updated index endpoint to filter results by hidden flag ([#415](https://github.com/PlaceOS/rest-api/pull/415))
- [PPT-2077] Added alert & dashboard controllers ([#414](https://github.com/PlaceOS/rest-api/pull/414))
- [PPT-1758] Added build service monitor functionality ([#413](https://github.com/PlaceOS/rest-api/pull/413))
- **uploads**: simple route to support base64 encoded api-keys
- [PPT-2172] Add endpoint to retrieve repo folder tree ([#411](https://github.com/PlaceOS/rest-api/pull/411))
- **uploads**: add simple download route
- **signage/playlists**: add approvals ([#409](https://github.com/PlaceOS/rest-api/pull/409))
- **utilities/current-user**: JWT invalidation
- **uploads**: add cache helpers ([#406](https://github.com/PlaceOS/rest-api/pull/406))
- **uploads**: add a tagging support ([#405](https://github.com/PlaceOS/rest-api/pull/405))
- **uploads**: add proxy download function
- PPT-2000 Add Azure 1-click integration ([#400](https://github.com/PlaceOS/rest-api/pull/400))
- add cluster rebalance and module node details ([#404](https://github.com/PlaceOS/rest-api/pull/404))
- PPT-2031 add endpoint to return unique zone tags ([#403](https://github.com/PlaceOS/rest-api/pull/403))
- **systems**: start and stop local modules [PPT-1872] ([#399](https://github.com/PlaceOS/rest-api/pull/399))
- **websocket/session**: allow privalege escalation
- PPT-1733 Add reload driver endpoint ([#396](https://github.com/PlaceOS/rest-api/pull/396))
- PPT-1701 refactored recompile/reload logic ([#395](https://github.com/PlaceOS/rest-api/pull/395))
- PPT-1517 Add Azure Storage support ([#392](https://github.com/PlaceOS/rest-api/pull/392))
- PPT-1470 Add lookup by email endpoint in domains controller ([#388](https://github.com/PlaceOS/rest-api/pull/388))
- PPT-1518 Added Uploads Listing Controller ([#391](https://github.com/PlaceOS/rest-api/pull/391))
- **systems**: add a filter for signage systems
- add crystal 1.13 support
- PPT-1396 Add search fields options to index endpoints ([#387](https://github.com/PlaceOS/rest-api/pull/387))
- PPT-1329: Removed git related methods from rest-api ([#386](https://github.com/PlaceOS/rest-api/pull/386))
- PPT-1323 Added endpoint for module error retrieval ([#382](https://github.com/PlaceOS/rest-api/pull/382))
- migrate to using redis service manager ([#380](https://github.com/PlaceOS/rest-api/pull/380))
- **short_url**: add api routes ([#379](https://github.com/PlaceOS/rest-api/pull/379)) [PPT-1237]
- integrate build service ([#370](https://github.com/PlaceOS/rest-api/pull/370))
- **chat_gpt/plugin**: interaction API ([#378](https://github.com/PlaceOS/rest-api/pull/378))
- add signage API [PPT-1040] ([#377](https://github.com/PlaceOS/rest-api/pull/377))
- **uploads**: add temp link env vars
- PPT-1085 Add OpenAI Tool Call support ([#369](https://github.com/PlaceOS/rest-api/pull/369))
- allow public.read to work
- **chat_gpt**: make the default API model configurable
- PPT-524 Integrate the build service into core ([#367](https://github.com/PlaceOS/rest-api/pull/367))
- **chat_gpt**: compress chats once tasks are completed ([#366](https://github.com/PlaceOS/rest-api/pull/366))
- **chat_gpt**: provides the current date and time with each request
- **chat_gpt/chat_manager**: migrate to using status where possible
- **chat_gpt**: update prompt with users details
- PPT-568 Added Controller for ChatBot ([#364](https://github.com/PlaceOS/rest-api/pull/364))
- **users**: enable user token access with appropriate scope
- PPT-864 fix and capture online and last seen activity ([#361](https://github.com/PlaceOS/rest-api/pull/361))
- **uploads**: improve upload validation ([#360](https://github.com/PlaceOS/rest-api/pull/360))
- **uploads**: improve documentation
- PPT-767 File Upload controller ([#357](https://github.com/PlaceOS/rest-api/pull/357))
- add concierge permissions PPT-746 ([#355](https://github.com/PlaceOS/rest-api/pull/355))
- **assets**: add permissions system PPT-743 ([#354](https://github.com/PlaceOS/rest-api/pull/354))
- **users**: PPT-53 Add User metadata search ([#353](https://github.com/PlaceOS/rest-api/pull/353))
- **notifications**: publish on subscription id ([#352](https://github.com/PlaceOS/rest-api/pull/352))
- **asset_types**: filter counts based on zone_id ([#349](https://github.com/PlaceOS/rest-api/pull/349))
- **assets**: add additional query options (PPT-669) ([#347](https://github.com/PlaceOS/rest-api/pull/347))
- **shard.lock**: bump opentelemetry-instrumentation.cr
- **assets**: add zone_id filtering
- PPT-520 ([#346](https://github.com/PlaceOS/rest-api/pull/346))
- **asset_manager**: change ids to strings ([#345](https://github.com/PlaceOS/rest-api/pull/345))
- **asset_manager**: [PPT-335] new asset manager endpoints ([#343](https://github.com/PlaceOS/rest-api/pull/343))
- **Dockerfile**: improve compile times and backtraces
- **webrtc**: add a call signaling controller ([#332](https://github.com/PlaceOS/rest-api/pull/332))
- **repositories**: add branch support ([#333](https://github.com/PlaceOS/rest-api/pull/333))
- **webhook**: add support for binary payloads ([#330](https://github.com/PlaceOS/rest-api/pull/330))
- **shards**: update shards ([#326](https://github.com/PlaceOS/rest-api/pull/326))
- **repositories**: add additional helper methods ([#317](https://github.com/PlaceOS/rest-api/pull/317))
- **systems**: additional options for querying using email ([#315](https://github.com/PlaceOS/rest-api/pull/315))
- **utilities/current-user**: log when an API key is being used ([#312](https://github.com/PlaceOS/rest-api/pull/312))
- **Dockerfile**: add support for ARM64 builds ([#297](https://github.com/PlaceOS/rest-api/pull/297))
- **users**: allow any authenticated user to list users ([#296](https://github.com/PlaceOS/rest-api/pull/296))
- **webhook**: add additional routes ([#293](https://github.com/PlaceOS/rest-api/pull/293))
- **application**: improve query result accuracy ([#290](https://github.com/PlaceOS/rest-api/pull/290))
- **users**: optionally include user metadata ([#288](https://github.com/PlaceOS/rest-api/pull/288))
- add metadata change signaling ([#286](https://github.com/PlaceOS/rest-api/pull/286))
- **users**: add route for deleting resource tokens ([#283](https://github.com/PlaceOS/rest-api/pull/283))

### Fix

- **settings**: never return ciphertext, align settings access
- **authentications**: stop returning strategy credentials
- **signage**: scope video wall sync zones to the system organisation
- **build_monitor**: require support access to monitor driver builds
- require authorization for domain lookup by default ([#476](https://github.com/PlaceOS/rest-api/pull/476))
- **scopes**: require write scope on mutating routes that skipped it ([#473](https://github.com/PlaceOS/rest-api/pull/473))
- **camera_snapshot**: accept any /proxy* device proxy path
- **openapi**: align schemas with serialized fields ([#471](https://github.com/PlaceOS/rest-api/pull/471))
- **openapi**: document Unix-second timestamps as integers ([#469](https://github.com/PlaceOS/rest-api/pull/469))
- **group_users**: don't return sensitive fields ([#462](https://github.com/PlaceOS/rest-api/pull/462))
- **users**: stop leaking password digests and SSO tokens ([#461](https://github.com/PlaceOS/rest-api/pull/461))
- **map-ai**: keep selected elements when the index is capped ([#460](https://github.com/PlaceOS/rest-api/pull/460))
- **auth**: take JWT sys_admin/support from the user record ([#459](https://github.com/PlaceOS/rest-api/pull/459))
- **security**: cap JWT permissions by the user's current admin/support
- **security**: enforce token/authority domain match for bare-host domains
- **security**: prevent SQL injection in uploads search and domain lookup
- **search**: match dotted room numbers like "4.23" as a single term
- **modules**: state lookup returns "null" for unset keys
- **mcp**: notify subscriptions once acknowledged
- **constants**: default source hostname
- **groups**: allow multiple roots
- **params**: accept JSON arrays for comma separated list params
- **signage**: samsung eink content duration
- **ms-token-exchange**: improve security
- **docker-compose**: pull MinIO images from quay.io
- **groups**: zone grants no longer flow to child groups
- **subsystem**: fixes for support subsystem access
- **signage/playlist_media**: bust signage caches on updates
- **signage/templates**: improve draft handling
- **signage/templates**: should return the drafts by default
- **models**: template widget validation fix
- **systems**: signage manager users can add and edit displays
- **tenant_consent**: retry Graph calls that race directory replication (PPT-2000) ([#440](https://github.com/PlaceOS/rest-api/pull/440))
- **signage**: stable index ordering for pagination
- **shard.lock**: remove same_thread references in libs
- **websocket/session**: subscription leak on close
- **shard.lock**: update required dependencies
- **security**: restrict driver listing, driver readme and zone trigger lookups to support users ([#435](https://github.com/PlaceOS/rest-api/pull/435))
- **zones**: querying for root zones
- **zones**: parent_id might be an empty string
- **zones**: tree view when not an admin
- **playlists**: provide content for shared playlists ([#434](https://github.com/PlaceOS/rest-api/pull/434))
- **webrtc**: RecaptchaFailed error handling ([#433](https://github.com/PlaceOS/rest-api/pull/433))
- **controllers/signage**: handle empty item_id strings
- **users**: disallow users to update email ([#431](https://github.com/PlaceOS/rest-api/pull/431))
- **uploads**: check for base64 encoding
- **uploads**: allow id to be base64 encoded
- **uploads**: allow id to be base64 encoded
- **zones**: handle case where no zone has a tag
- **asset_types**: index filters now function as expected
- module connected state ([#428](https://github.com/PlaceOS/rest-api/pull/428))
- **metadata**: guest JWT access more flexible
- **drivers**: readme endpoint ([#425](https://github.com/PlaceOS/rest-api/pull/425))
- **modules**: [PPT-2332] fix logQL search query ([#424](https://github.com/PlaceOS/rest-api/pull/424))
- **signage/playlist_media**: support deleting azure uploads
- **uploads**: improve final part upload
- **uploads**: azure block id generation
- **signage/playlist_media**: flawed cleanup query
- **ms-token-exchange**: requires resource to be specified
- **uploads**: simple download glob fix
- **asset_types**: [PPT-1631] use single = in sql ([#408](https://github.com/PlaceOS/rest-api/pull/408))
- **signage/triggers**: playlist application
- **utilities/permissions**: should select highest permisson first
- **utilities/current-user**: when using an x-api-key
- **application**: logging backtraces in production
- **shard.lock**: revert changes to azblob
- **uploads**: file_size should support Int type
- **modules**: remove compiled flag for performance
- **uploads**: before_action required for download proxy
- **systems**: prevent bypass of email downcase ([#402](https://github.com/PlaceOS/rest-api/pull/402))
- **Dockerfile**: make git certificate store is explicit
- **asset_types**: PPT-1803 index endpoint when no matching entries found ([#398](https://github.com/PlaceOS/rest-api/pull/398))
- **metadata**: modify permissions check on edit
- **webhook**: don't include spaces in user_id
- **asset_types**: Refactor endpoint to respect zone_id param ([#397](https://github.com/PlaceOS/rest-api/pull/397))
- **systems**: use must for public and signage filters
- **signage**: errors when no playlists scheduled
- **signage**: caching and cache busting updates
- **signage/playlists**: name field sort
- **signage/playlists**: sort by name
- **signage/playlist_media**: don't cleanup media still in use
- **specs**: clean and fix specs ([#384](https://github.com/PlaceOS/rest-api/pull/384))
- **repositories**: list the files on the correct branch ([#383](https://github.com/PlaceOS/rest-api/pull/383))
- **logging**: PPT-1368 - logging to use placeos-log-backend ([#381](https://github.com/PlaceOS/rest-api/pull/381))
- **repositories**: obtaining driver list
- **short_url**: svg rendering
- **playlist_media**: remove media from bucket
- **changefeeds**: ensure change listener for drivers table remain intact ([#375](https://github.com/PlaceOS/rest-api/pull/375))
- **user**: change WorktimePreference day to day_of_week ([#372](https://github.com/PlaceOS/rest-api/pull/372))
- **chatgpt**: provide day of the week details
- **root**: pg healthcheck with aurora db
- **uploads**: remove . from ext check
- allow start and stop of modules
- **resource**: replaced change feed iterator with async closure
- **eventbus**: handle read replica race conditions
- **eventbus**: handle read replica race conditions
- **asset_types**: zone filtering for counts ([#350](https://github.com/PlaceOS/rest-api/pull/350))
- **assets**: sort by id
- **assets**: authenticated users can view
- domain check skipped for x-api-keys ([#342](https://github.com/PlaceOS/rest-api/pull/342))
- **modules**: [PPT-32] search query ([#341](https://github.com/PlaceOS/rest-api/pull/341))
- **webrtc/clustered_sessions**: initializer spelling
- **webrtc**: exit signal not firing
- **webrtc**: make index route public ([#340](https://github.com/PlaceOS/rest-api/pull/340))
- edge exec lookup ([#329](https://github.com/PlaceOS/rest-api/pull/329))
- **repositories**: driver details when not using master branch ([#327](https://github.com/PlaceOS/rest-api/pull/327))
- **webhook**: resolve 404 on friendly webhook URI ([#325](https://github.com/PlaceOS/rest-api/pull/325))
- **edge/connection**: refactor how connections are handled ([#324](https://github.com/PlaceOS/rest-api/pull/324))
- **shard.lock**: bump core-client to fix cluster listing ([#323](https://github.com/PlaceOS/rest-api/pull/323))
- **webhook**: obtain body data before parsing params ([#320](https://github.com/PlaceOS/rest-api/pull/320))
- **repositories**: use frontend-loader to grab commits
- **Dockerfile**: add git to the image for querying remotes ([#318](https://github.com/PlaceOS/rest-api/pull/318))
- **utilities/scopes**: add `public` scope to scope list API ([#311](https://github.com/PlaceOS/rest-api/pull/311))
- **domains**: before action must set instance variable ([#310](https://github.com/PlaceOS/rest-api/pull/310))
- **Dockerfile**: include application dependencies in build
- **Dockerfile**: don't use edge libraries ([#298](https://github.com/PlaceOS/rest-api/pull/298))
- **websocket**: close write_channel on cleanup ([#291](https://github.com/PlaceOS/rest-api/pull/291))
- **metadata**: users can create their own metadata ([#287](https://github.com/PlaceOS/rest-api/pull/287))

### Refactor

- **users**: obtain resource tokens via User#resource_token from models ([#452](https://github.com/PlaceOS/rest-api/pull/452))
- [PPT-2293] Allow support users to start/stop modules ([#421](https://github.com/PlaceOS/rest-api/pull/421))
- **Cluster**: Get endpoint to return load only when include_status is false ([#410](https://github.com/PlaceOS/rest-api/pull/410))
- migrate to postgres ([#328](https://github.com/PlaceOS/rest-api/pull/328))

### Perf

- **signage**: resolve viewer zones in the database
- **metadata**: remove metadata querying ([#289](https://github.com/PlaceOS/rest-api/pull/289))

## v1.48.0 (2022-06-01)

### Feat

- **users**: add route for reviving a deleted user ([#280](https://github.com/PlaceOS/rest-api/pull/280))

## v1.47.1 (2022-05-17)

### Fix

- **repositories**: inconsistent pull responses ([#277](https://github.com/PlaceOS/rest-api/pull/277))

## v1.47.0 (2022-05-16)

### Feat

- **repositories**: new method for repository pull feedback ([#275](https://github.com/PlaceOS/rest-api/pull/275))

## v1.46.0 (2022-05-10)

### Feat

- **users**: resource token to default to first oauth app ([#273](https://github.com/PlaceOS/rest-api/pull/273))

## v1.45.0 (2022-05-06)

### Feat

- **controller/metadata**: add pagination for `query` route ([#271](https://github.com/PlaceOS/rest-api/pull/271))

## v1.44.4 (2022-05-06)

### Fix

- **controller/edges**: include `x_api_token` in Edge creation response ([#270](https://github.com/PlaceOS/rest-api/pull/270))

## v1.44.3 (2022-05-04)

### Fix

- **controller/edges**: default to logged in user ID

## v1.44.2 (2022-05-03)

### Fix

- **logging**: remove extra call to configure OpenTelemetry

## v1.44.1 (2022-05-03)

### Fix

- update `placeos-log-backend`

## v1.44.0 (2022-05-03)

### Feat

- **metadata**: PATCH to patch `details`, PUT to replace ([#269](https://github.com/PlaceOS/rest-api/pull/269))

## v1.43.2 (2022-04-30)

### Fix

- update `placeos-compiler`

## v1.43.1 (2022-04-28)

### Fix

- **telemetry**: seperate telemetry file

## v1.43.0 (2022-04-27)

### Feat

- **logging**: configure OpenTelemetry

## v1.42.0 (2022-04-26)

### Feat

- **logging**: add configuration by LOG_LEVEL env var

## v1.41.0 (2022-04-14)

### Feat

- **controllers/users**: ensure user_id continuity ([#265](https://github.com/PlaceOS/rest-api/pull/265))

## v1.40.0 (2022-04-14)

### Feat

- **metadata**: add `include_parent` to index

## v1.39.0 (2022-04-08)

### Feat

- **controller/metadata**: add an index method ([#264](https://github.com/PlaceOS/rest-api/pull/264))

## v1.38.0 (2022-04-06)

### Feat

- **repositories**: add releases endpoint ([#262](https://github.com/PlaceOS/rest-api/pull/262))

## v1.37.0 (2022-03-28)

### Feat

- add driver response codes to public API ([#261](https://github.com/PlaceOS/rest-api/pull/261))

## v1.36.0 (2022-03-28)

### Feat

- **user**: query by single email ([#260](https://github.com/PlaceOS/rest-api/pull/260))

## v1.35.1 (2022-03-23)

### Refactor

- **controllers**: remove `find_<model>` from `current_<model>` ([#259](https://github.com/PlaceOS/rest-api/pull/259))

## v1.35.0 (2022-03-23)

### Feat

- **metadata#history**: add `/metadata/:parent_id/history` ([#258](https://github.com/PlaceOS/rest-api/pull/258))

## v1.34.0 (2022-03-17)

### Feat

- set modifier for metadata and settings ([#256](https://github.com/PlaceOS/rest-api/pull/256))

## v1.33.4 (2022-03-03)

### Fix

- **controllers/modules**: extract status from exec response ([#242](https://github.com/PlaceOS/rest-api/pull/242))

## v1.33.3 (2022-03-02)

### Fix

- **systems execute**: fix response using driver status codes ([#240](https://github.com/PlaceOS/rest-api/pull/240))

## v1.33.2 (2022-03-02)

### Refactor

- **api**: `put_redirect` to prevent manual  update redirect ([#239](https://github.com/PlaceOS/rest-api/pull/239))

## v1.33.1 (2022-03-01)

### Fix

- **flux**: add support for influx query authentication tokens

## v1.33.0 (2022-03-01)

### Feat

- influx query proxy route on `/api/v2/query` ([#238](https://github.com/PlaceOS/rest-api/pull/238))

## v1.32.0 (2022-02-24)

### Feat

- **logging**: change severity via `LOG_LEVEL` environment variable ([#237](https://github.com/PlaceOS/rest-api/pull/237))

## v1.31.1 (2022-02-24)

### Feat

- **root**: add additional logging to signal requests ([#234](https://github.com/PlaceOS/rest-api/pull/234))
- **controllers:root**: add `/platform` to render platform metadata ([#228](https://github.com/PlaceOS/rest-api/pull/228))
- **users controller**: add support for user model soft delete ([#224](https://github.com/PlaceOS/rest-api/pull/224))
- **assets**: add controller & spec ([#222](https://github.com/PlaceOS/rest-api/pull/222))
- add helper methods for authenticating MQTT websocket access ([#219](https://github.com/PlaceOS/rest-api/pull/219))
- **api**: forward `user_id` for module executes ([#217](https://github.com/PlaceOS/rest-api/pull/217))
- **cluster api**: timeout requests for process details ([#208](https://github.com/PlaceOS/rest-api/pull/208))
- **users**: look up with authority ([#206](https://github.com/PlaceOS/rest-api/pull/206))

### Fix

- **root**: expose `/platform` ([#236](https://github.com/PlaceOS/rest-api/pull/236))
- **settings**: return models in same order as previously ([#229](https://github.com/PlaceOS/rest-api/pull/229))
- swallow channel errors in single document changefeeds ([#227](https://github.com/PlaceOS/rest-api/pull/227))
- **authentications controller**: authority_id param is optional
- **mqtt controller**: deny flag is also a read flag ([#223](https://github.com/PlaceOS/rest-api/pull/223))
- root service mocks ([#215](https://github.com/PlaceOS/rest-api/pull/215))
- session debug failures ([#207](https://github.com/PlaceOS/rest-api/pull/207))
- update scopes path
- **root**: forward status from rubber-soul ([#202](https://github.com/PlaceOS/rest-api/pull/202))
- **session**: scrub invalid UTF-8 chars from driver responses ([#201](https://github.com/PlaceOS/rest-api/pull/201))

### Refactor

- **edge**: ApiKey for edge token ([#235](https://github.com/PlaceOS/rest-api/pull/235))
- param getters ([#210](https://github.com/PlaceOS/rest-api/pull/210))
- `rubber-soul` -> `search-ingest` ([#211](https://github.com/PlaceOS/rest-api/pull/211))
- **api**: unify boolean param handling ([#209](https://github.com/PlaceOS/rest-api/pull/209))
- websocket api ([#203](https://github.com/PlaceOS/rest-api/pull/203))
- **spec**: use module class_getter for auth header ([#205](https://github.com/PlaceOS/rest-api/pull/205))

## v1.30.2 (2021-10-14)

### Feat

- **utilities current user**: x-api-key needs param support ([#197](https://github.com/PlaceOS/rest-api/pull/197))

### Refactor

- session writes ([#200](https://github.com/PlaceOS/rest-api/pull/200))
- use new dispatch endpoint ([#196](https://github.com/PlaceOS/rest-api/pull/196))

## v1.30.1 (2021-10-08)

### Fix

- **session**: args is optional ([#195](https://github.com/PlaceOS/rest-api/pull/195))
- **responders**: callback skipped on model creation ([#193](https://github.com/PlaceOS/rest-api/pull/193))
- **api/modules**: remove parent index query
- **api:cluster**: improve error handling when requesting core status

### Refactor

- **user**: use new Email struct ([#194](https://github.com/PlaceOS/rest-api/pull/194))

## v1.30.0 (2021-09-16)

### Feat

- add Granular OAuth Scopes ([#169](https://github.com/PlaceOS/rest-api/pull/169))
- metadata endpoints on entites ([#167](https://github.com/PlaceOS/rest-api/pull/167))
- log context for failed version queries
- user lookup via secondary indices
- **api-keys**: provide a method for inspecting the keys JWT ([#155](https://github.com/PlaceOS/rest-api/pull/155))
- add api key CRUD methods ([#154](https://github.com/PlaceOS/rest-api/pull/154))
- **versions**: add source version to cluster

### Fix

- **shard.override.yml**: use correct rethinkdb override
- **api:repositories**: account for branches in commit listing ([#181](https://github.com/PlaceOS/rest-api/pull/181))
- **users**: user ids don't always start_with table_name ([#172](https://github.com/PlaceOS/rest-api/pull/172))
- **api/repositories**: pull on each pull request ([#148](https://github.com/PlaceOS/rest-api/pull/148))
- **session**: shrink caches, sync access

### Refactor

- **session**: better log contexts

### Perf

- **controller/systems**: use tally_by

## v1.29.0 (2021-07-06)

### Feat

- **root**: add promises for service versions
- add service versions route
- **root**: add `Version`
- add JSON schema CRUD routes
- **controllers/user:destroy**: render errors
- **controllers/repositories**: support branch switching

### Fix

- **controllers/metadata**: start json array
- **responders**: turn render_json into macro
- **metadata**: params typo
- **controllers/metadata**: ensure presence of `name` param
- **reponders**: correct method on JSON
- **controllers/users**: groups query info leak
- **controllers/users**: better rendering of User json
- **controller/root**: remove Nil types, add rest-api to versions
- **root**: correct URIs for core + dispatch
- change construct_versions to macros
- service routes
- **repositories**: client error for invalid reqs
- **logging**: set progname

### Refactor

- **controllers/metadta**: remove NamedTuple
- **responders**: pass a JSON::Builder instead of response IO
- try to get service version spec running

### Perf

- **controllers/metadata**: use IO to render iterator

## v1.27.0 (2021-04-29)

### Feat

- **log**: configure raven log backend and exception handler
- **logging**: register log level change signals

### Refactor

- **current_user**: touch-up

## v1.26.1 (2021-04-14)

### Feat

- **session**: catch errors in debug message handler
- **root**: add a healthcheck that ensures the presence of etcd/rethinkdb/redis
- **controller:drivers**: return compilation output if binary not found

### Fix

- **session**: parse `Log::Severity` from value in debug frame
- **users controller**: get body from IO
- **users controller**: allow assignment of admin attributes
- **root**: reuse db connection
- **logging**: update dependencies to fix logging
- **controller:authentications**: restrict to admin

### Refactor

- **logging**: base beneath self, rather than APP_NAME
- **controllers**: DRY out access to module state
- **controllers**: consistent error response
- **constants**: move constants to a seperate file
- **controller:cluster**: use `id` instead of `core_id`

## v1.21.0 (2021-03-03)

### Feat

- add logstash support
- **users**: find user using email or id

### Fix

- **controller:cluster**: empty array on key miss
- **config**: report logs in milliseconds only
- **controller:repositories**: force compile interface repositories

## v1.20.0 (2021-01-28)

### Feat

- **config**: verbose clustering logs behind PLACE_VERBOSE_CLUSTERING
- **controllers:users**: add a bulk group query endpoint

### Refactor

- **controllers**: use 400 over 422 for missing params
- **controllers**: save_and_respond accepts mutation block

## v1.18.3 (2021-01-21)

### Feat

- **controller:edge**: add CRUD, and token method
- **edge**: implement edge proxy
- **controller:edge**: implement connection manager

### Fix

- **controller:users**: pull String out of IO for double parse
- **controllers:user**: prevent privilege escalation via bulk assignment
- **controller:drivers**: use HTTP status type directly
- build action
- **controller:oauth_applications**: restrict to admin
- clashing route

### Refactor

- **controllers**: reduce redundant assignments
- **controller**: safe request body accessor
- **controller:cluster**: edge observability
- **controllers:repositories**: enum methods

## v1.18.1 (2020-12-03)

### Feat

- **metadata**: add support for editors based on roles
- **session**: provide some more error context to logs

### Fix

- docker compose test ([#69](https://github.com/PlaceOS/rest-api/pull/69))

### Refactor

- **controller:repositories**: use `limit` rather than `count` for commit listing

## v1.17.11 (2020-10-21)

### Fix

- **spec:helper**: correct order of imports

## v1.17.10 (2020-10-14)

### Feat

- **app**: add environment list behind `-e` or `--env`
- **metadata**: allow users to edit their metadata

### Fix

- **log**: register Log backends before deps have chance to log anything

### Refactor

- **session**: use exhaustive case for websocket messages

## v1.17.8 (2020-09-23)

### Feat

- allow guest access to zone details ([#59](https://github.com/PlaceOS/rest-api/pull/59))
- **exec error**: respond with JSON
- **exec error**: return failure details

### Fix

- **controller:modules**: check boolean param is nil, rather than truthy
- minor typos

### Refactor

- remove Hash kernel extension
- **controllers**: lazy getters
- **responders**: use `case ... in` when matching driver error codes

## v1.17.6 (2020-09-09)

### Feat

- **webhook**: include query params
- allow guests to get the details of the room
- allow signal to accept guest scopes
- **authorize!**: ensure correct scope is in use
- **app**: display commit and build time in logs

### Fix

- **webhook**: skip checking oauth scope
- **app.cr**: remove newline char from build time

### Refactor

- lazy getters

## v1.17.3 (2020-08-14)

## v1.17.2 (2020-08-14)

### Feat

- **users**: provide a method for updating admin attributes
- **user**: add scope to refresh request
- **users**: support for managing SSO resource tokens

### Fix

- **controllers:root**: skip setting of user_id for root
- **rest-api**: expires check is clearer
- **controller:metadata**: consistent updates to `details`
- **users**: return token after being refreshed
- **Dockerfile**: ensure valid certificates and timezone info
- **users**: ensure refresh token present
- **users**: resolve nilables
- **users**: ensure internals are present
- **controller:metadata**: default include parent metadata in children route
- **system-triggers**: missing exec enabled update param

### Refactor

- update placeos-models

## v1.16.4 (2020-07-15)

### Fix

- **controller:repositories**: allow edits to Interface repository URIs

## v1.16.3 (2020-07-15)

### Feat

- **controller:repositories**: support branch listing for interface repositories

### Fix

- **controller:systems**: run save callbacks on remove module
- **controller:repositories**: asynchronously pull Interface repositories

## v1.15.1 (2020-07-08)

### Feat

- **controller:metadata**: generic metadata controller
- **controller:system-triggers**: add a `complete` param for show and index

### Fix

- **modules**: don't double serialize exec result
- **webhook**: remove additional parsing from exec response
- **webhook**: response is double JSON parsed
- **webhook**: simplify exec style webhook
- **config**: TRIGGERS_URI optional
- **webhook**: add TRIGGER_URI ENV var
- **webhook**: triggers port
- **webhook**: skip authentication
- **metadata**: parent_id optional on create
- **controller:zone-metadata**: correctly generate filtered metadata
- **controller:systems**: filter by trigger_id

## v1.13.5 (2020-06-29)

### Feat

- allow users to be created for other domains
- add secrets and clean up constants

## v1.13.4 (2020-06-24)

## v1.13.3 (2020-06-22)

## v1.13.1 (2020-06-19)

### Feat

- **controller:systems**: add `emails` filter to index`

### Fix

- **controller:drivers**: synchronous recompile
- **app controller**: logger
- **config**: 0.35 logs
- **Log**: use `Log#setup`
- **controller:modules**: update neuroplastic

### Refactor

- **root**: use RubberSoul::Client
- **controllers**: set_collection_headers shortcut for fixed collections

## v1.12.0 (2020-06-16)

### Feat

- **controller:triggers**: add instances route

## v1.11.0 (2020-06-16)

### Feat

- allow querying for multiple email addresses
- **systems**: helper for finding by resource email

## v1.10.2 (2020-06-05)

## v1.10.0 (2020-06-03)

### Feat

- **controller:brokers**: implement Brokers controller
- use the shared discovery instance
- allow sending the bearer token via cookie

### Fix

- **spec:modules**: explicit overload fix

### Refactor

- rename `placeos-rest-api`

## v1.8.4 (2020-05-14)

## v1.8.3 (2020-05-13)

### Fix

- **controller:settings**: decrypt response for creates and updates

## v1.8.1 (2020-05-04)

### Feat

- **controller:repositories**: handle `Interface` type repositories

### Fix

- **controller:repositories**: upcase 'HEAD'

## v1.7.1 (2020-05-01)

### Feat

- **users controller**: add destroy method

### Fix

- **users controller**: @user is nilable

### Refactor

- migrate to Log

## v1.6.0 (2020-04-20)

### Feat

- **controller:drivers**: add core compilation status for the driver

### Fix

- **users controller**: user params come from request body

## v1.5.1 (2020-04-15)

### Feat

- **controller:drivers**: use HTTP codes
- **controllers**: add `../drivers/:id/compiled` and `../modules/:id/load`
- **dockerfile**: bump crystal version
- add support for crystal 0.34
- **dockerfile**: don't run process as root

### Fix

- displaying cluster details in various states
- displaying cluster details in various states

## v1.4.1 (2020-04-08)

## v1.4.0 (2020-04-06)

### Feat

- **controller:systems**: add `GET ../systems/:system_id/zones`
- **drivers**: add support for recompilation
- **systems**: add additional filters
- **oauth_apps**: add support for filtering by authority
- **controller:modules**: `complete` boolean param for `show` route
- **controller:root**: add `build_time` and `commit` fields for `GET /version`
- **zone_metadata**: allow use of put or post verbs
- **zone_metadata**: initial work metadata API
- **zones**: add filtering zones by parent
- **settings**: add `GET ../settings/:id/history`
- **controller:settings|modules**: implement `GET ../:id/settings`
- **modules**: include driver details in system_id request
- **root controller**: add signal endpoint
- **systems**: delete module to return control system
- **controllers:systems**: add/remove modules
- **system controller**: add key ordering to function listing
- **cluster controller**: introspect the cluster
- add timeout for repository pull
- **controller:repositories**: implement pull
- **session**: debug/ignore
- **root.cr**: add cluster details endpoint
- alias PATCH with PUT
- include methods for re-indexing elastic
- **Dockerfile**: build images using alpine
- improve authentication / authorisation
- **systems controller**: improve system edit error messages
- improve listing and pagination of data
- show error backtrack in development
- throw a 400 error for JSON parsing errors
- **Dockerfile**: build a minimal image
- **session**: add ping / pong support for JS clients
- **authentication crud**: adds routes for LDAP SAML and OAuth
- add domains and applications
- **repositories controller**: add driver details endpoint
- **repositories**: add driver listing and commit listing
- **repositories**: add support driver repository CRUD
- **webhooks**: initial work on trigger API
- **controllers webhook**: simplified webhook controller (wip)
- **controllers/modules**: exec

### Fix

- PUT route before actions
- **dockerfile**: typo in Dockerfile
- **controller:zone_metadata**: correct `find!` signature
- **utilities:responders**: fix double merge
- update model queries
- **controller:systems**: use `Model::Module.in_control_system` query
- **zone_metadata**: results array key is not nillable
- **zone metadata**: return value not required
- **zone metadata**: use each with object
- **zone metadata**: no requirement for `to_a`
- **zone metadata**: no requirement for `to_a`
- **zone_metadata**: enforce security on put verb
- **zone_metadata**: use database filter
- **zone_metadata**: use database filter
- **zone_metadata**: format and ameba cleanup
- **controller:systems**: honour `ignore_startstop` field for Module
- **systems**: fix response overload
- **systems**: execute request double encodes
- **zones**: comma seperate tags when filtering by tags
- **controller:application**: check `Content-Type` starts with media-type 'application/json'
- **system controller**: module delete routes
- change how modules are removed from systems
- **cluster controller**: error details are not strings
- **controllers:modules**: don't attempt to merge system attributes when module not associated
- **session**: debug messages include the severity
- **pagination**: next link now maintains query params
- **cluster controller**: map drivers not details
- **cluster controller**: paramater names
- **session**: send level in debug frames, struct response, close socket in `ignore`
- **session**: clean up websockets
- migrate request id to Int64
- **session.cr**: id is a uint64
- **config.cr**: compress hander does not work with websockets
- **controllers**: set `request_id` before authorization check
- **controller:systems**: raise if no core instance registered when consistent hashing
- **controllers**: correct PUT update route alias to include an id param
- **constants**: improved version extraction
- issues with user controller responses
- **systems controller**: precondition failed for missing version
- **system controller**: improve error messages
- **spec**: update to new result format
- **spec helper**: update to new result format
- check for next page of results
- **Docker**: use `-c` flag for health check
- **Dockerfile**: include the hosts file in image
- **Docker**: provide a simple health check option
- migrate to new discovery interface
- get_parts moving into RemoteDriver
- **repositories**: details method was named incorrectly
- **webhooks**: compile

### Refactor

- `ACAEngine` -> `PlaceOS`, `engine-api` -> `rest-api`
- **utils:severity_converter**: factor `SeverityConverter` out into its own file
- **controllers/zones**: remove unneccessary rescue block

### Perf

- use `reverse!` where appropriate
- **controller:systems**: prefer update over replace
- **controller:systems**: improve system module `running` state toggle query

## v1.3.0 (2019-12-04)

### BREAKING CHANGE

- paths for requests require a slight change

### Feat

- module exec, system exec, refactor System's remove route
- migrate to new error handler
- add support for triggers
- **controller/systems**: implement `/systems/:sys_id/types``
- **controllers/settings**: implement basic settings api logic
- **session**: session error
- **action-controller**: upgrade to v2.0
- **controllers/systems**: include core client
- **model/repository**: default to Type::Driver
- **logging**: scrub bearer_tokens and secrets from production logs
- **shard.yml config**: add and configure service discovery
- **model:module**: spec merging module settings
- **model:module**: add #merge_settings that respects settings hierarchy
- **models**: add settings module
- **model**: add driver_name field to Module

### Fix

- **config**: syntax error in logger initialisation
- actually send the error response in create bindings
- update lock file
- **session**: implement exec websocket request
- **root**: correct root path
- **systems**: update hound-dog discovery calls
- **session_manager**: use the global logger
- **model:module**: include driver to fix type resolution
- **user**: remove scrypt, discard password logic

### Refactor

- update tagged logs, remove casts scattered through controllers
- **controllers/systems**: update exec/state routes
- **session**: place class under ACAEngine namespace to reduce namespacing requirements
- **controllers/zones**: remove `data` look up on a zone
- **systems**: websocket api `/systems/bind` -> `/systems/control`
- remove `#not_nil!` in favour of `#as(T)`
- **spawn**: set same_thread in anticipation of multi-threading support
- **controllers/systems**: funcs -> functions, exec -> execute
- **models**: separate models
- **api**: change version routing "v1" -> "v2"
- Engine -> ACAEngine
