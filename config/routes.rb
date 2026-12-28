Rails.application.routes.draw do
  root "diary#show"

  # Onboarding is the only reachable surface until an account exists (SPEC §6.1).
  resource :onboarding, only: [ :show, :update ], controller: "onboarding" do
    # The two polled frames, and the two ways out of the setup screen.
    get  :first_reading
    get  :setup_progress
    post :enter
    post :recheck
    post :new_password
    post :restore_again
  end

  resource :session, only: [ :new, :create, :destroy ] do
    post :options, on: :collection
  end

  resources :passkeys, only: [ :create, :update, :destroy ] do
    post :options, on: :collection
    # The assertion a registration has to be vouched for with (SPEC §6.1).
    post :proof_options, on: :collection
  end

  # The devices signed in, and signing one — or all the others — out. Not
  # `resources :sessions`, which would collide with the singular `session_path`
  # above; and "device" is the word the profile page uses (SPEC §6.1).
  resources :devices, only: [ :destroy ] do
    # as: "" names it `devices_path`, which `only: [ :destroy ]` does not
    # generate on its own.
    delete "", on: :collection, action: :destroy_others, as: ""
  end

  # Claiming an account that has no passkey at all. Both actions refuse unless
  # Account.unclaimed? — see ClaimsController.
  post "claim/options" => "claims#options", as: :claim_options
  post "claim" => "claims#create", as: :claim

  # No web escape hatch: this link only exists if someone with SSH access ran
  # bin/rails diaberry:recovery (SPEC §6.1).
  get "recovery/:token" => "recoveries#show", as: :recovery

  # The same idea for a server nobody has claimed yet: on a gated deployment
  # the wizard and the claim flow stay shut until someone with SSH runs
  # bin/rails diaberry:setup_link (SPEC §6.1).
  get "setup/:token" => "setup#show", as: :setup
  # The box on the closed door for a deployment with a setup code (SPEC §6.1).
  # Answers 404 unless one is set, so a plain install shows no trace of it; a
  # refresh of the page a wrong code came back on lands on the door.
  post "setup" => "setup#create", as: :setup_code
  get  "setup" => redirect("/onboarding")

  resource  :diary, only: :show, controller: "diary"
  resources :days,  only: :show, param: :date, constraints: { date: /\d{4}-\d{2}-\d{2}/ }

  resources :day_tags, only: [ :create ] do
    delete "", on: :collection, action: :destroy
  end

  resource :patterns, only: :show, controller: "patterns"
  # The last section of Patterns, fetched when it is scrolled to (SPEC §8.4.8).
  get "patterns/time_machine", to: "time_machine#show", as: :time_machine
  get "patterns/time_machine/:month", to: "time_machine#month", as: :time_machine_month,
                                      constraints: { month: /\d{4}-\d{2}/ }

  # The hand-kept settings sheet and its timeline (SPEC §8.11). A setting's key
  # is "section/row" or "preset:<id>/row", so it carries a slash and is matched
  # the way a treatment id is: everything up to the end.
  resource :therapy, only: :show, controller: "therapy" do
    # The first run's one irreversible step: from here the timeline exists and
    # every change is recorded (SPEC §8.11.6).
    post :start
  end
  namespace :therapy do
    patch "settings/*key", to: "settings#update", as: :setting, format: false
    # The month grid behind "It was earlier", in a frame of its own so that
    # stepping months does not take the half-typed change sheet with it.
    get "calendar", to: "calendar#show"
    # A timeline entry's reason and date, and removing one. No :create — an
    # entry is written by saving a setting, never by hand (SPEC §8.11.4).
    resources :changes, only: [ :update, :destroy ]
    # The user's own preset groups (SPEC §8.11.5). No :update — a preset's rows
    # are ordinary settings and edit through the change sheet like any other.
    # `finish` is its Create button: the preset is built, and goes on the timeline.
    resources :presets, only: [ :create, :destroy ] do
      patch :finish, on: :member
    end
    # Close on the Loop / AndroidAPS "this list is in beta" notice (SPEC §8.11.9).
    resource :beta_notice, only: :destroy
    # "Keep Trio's defaults for these 23" — a whole section confirmed in one
    # tap rather than twenty-three rows opened (SPEC §8.11.6).
    post "sections/:id/keep_defaults", to: "sections#keep_defaults",
         as: :section_keep_defaults
  end

  # /appointment reads better than /appointment_desk; the helper keeps the
  # longer name because `appointment_path` already belongs to a filed visit.
  get "appointment" => "appointment_desk#show", as: :appointment_desk
  resources :questions, only: [ :create, :update, :destroy ] do
    patch :move, on: :member
  end

  # Ignore, from a pattern row (SPEC §8.4.2). Create only: an ignore expires on
  # its own and there is nothing to undo by hand.
  resources :pattern_mutes, only: :create

  # No :show — an experiment is read in the section it lives in (SPEC §8.4.3).
  # `destroy` is a soft delete: a closed run is still a change that happened.
  resources :experiments, only: [ :create, :update, :destroy ] do
    member do
      post :stop
      post :archive
      post :extend_run, path: "extend"
    end
    # Cancelling the card opened from an appointment note is a POST, not a
    # link: the note rides back in the body, because it is 🔒 and must never
    # travel in a URL (SPEC §8.5).
    collection do
      post :cancel
    end
  end
  # No :update — a filed visit is frozen, note included (APPOINTMENTS-2.0.md §8.3).
  resources :appointments, only: [ :create, :show, :destroy ]

  resources :reports, only: [ :index, :create, :show, :destroy ]

  resource :profile, only: [ :show, :update ], controller: "profile"
  # Trips and moves, from Profile's time zone window (SPEC §8.8).
  resources :zone_periods, only: [ :create, :update, :destroy ]
  resource :nightscout_connection, only: [ :update ], controller: "nightscout_connection" do
    post :refresh
    # "Last 3 months" / "Everything I have" in the Manage panel: a longer walk
    # for a Sidecar account that was set up with two weeks (SPEC §8.8.4).
    post :history
    # "Try now" on a history walk that is waiting to try again (SPEC §5.4).
    post :try_now
  end
  # The two halves of "Where my data comes from": which door the data arrives
  # through, and the password it arrives with (SPEC §8.8.4).
  resource :source_mode, only: [ :update ], controller: "source_mode" do
    post :stop_reading
  end
  resource :upload_credential, only: [ :create, :update ], controller: "upload_credential"
  # POST, not GET: each download carries a fresh WebAuthn assertion, and a
  # signed link is not a thing a browser can be asked to produce (SPEC §6.1).
  resource :export, only: [], controller: "export" do
    post :csv
    post :berry
  end
  resource :account, only: [ :destroy ], controller: "account"
  # Importing from a backup, from the profile (SPEC §8.8 item 6b): choose, agree
  # with a word and a passkey, and watch it go. One address with four states.
  resource :berry_import, only: [ :show, :create, :update, :destroy ], controller: "berry_import" do
    get :progress
    post :retry
    post :unlock
  end
  resources :tags, only: [ :create, :destroy ]
  resources :shares, only: [ :create, :destroy ] do
    member do
      post :invite
      post :setup_link
    end
  end

  # The X on the install banner. A DELETE, because dismissing it removes
  # something (SPEC §7.5); the cadence it writes lives in a cookie, not a row.
  resource :install_banner, only: [ :destroy ], controller: "install_banner"

  # The onboarding tour's one write (SPEC §8.13): it is over for this person.
  # A PATCH that sets `users.tour_finished_at` once and answers the same on every
  # repeat. Nothing else about the tour ever reaches the server.
  resource :tour, only: [ :update ], controller: "tour"

  # The saved screens the tour plays on, handed over like files (SPEC §8.13).
  get "tour/screens/:name" => "tour_screens#show", as: :tour_screen,
      constraints: { name: Regexp.union(Tour::Screens::NAMES) }

  # The Close on Profile's backup card (SPEC §8.8): the same cookie mechanism,
  # except that what it hides comes back after a week.
  resource :backup_notice, only: [ :destroy ], controller: "backup_notice"

  # Where a host with no terminal makes its backup key and shows the private half
  # once (SPEC §13.3). 404 anywhere else.
  resource :backup_key, only: [ :show, :create ], controller: "backup_key"

  # The write door: in Default mode Diaberry is the Nightscout an AID uploads
  # to, so these are Nightscout's own paths, at the origin root (SPEC §5.10).
  # The `.json` suffix both clients sometimes send is Rails' own `(.:format)`.
  scope "api/v1", module: "beacon", as: "api_v1", defaults: { format: :json } do
    get    "status",           to: "write_door#site_status"
    get    "experiments/test", to: "write_door#experiments_test"
    get    "verifyauth",       to: "write_door#verifyauth"
    get    "entries/current",  to: "write_door#entries_current"
    get    "entries(/sgv)",    to: "write_door#entries"
    post   "entries",          to: "write_door#create_entries"
    delete "entries",          to: "write_door#destroy_entries"
    get    "treatments",       to: "write_door#treatments_index"
    post   "treatments",       to: "write_door#create_treatments"
    put    "treatments",       to: "write_door#update_treatments"
    delete "treatments/:id",   to: "write_door#destroy_treatment", constraints: { id: %r{[^/]+} }
    delete "treatments",       to: "write_door#destroy_treatments"
    get    "devicestatus",     to: "write_door#devicestatus_index"
    post   "devicestatus",     to: "write_door#create_devicestatus"
    get    "profile/current",  to: "write_door#profile_current"
    get    "profile",          to: "write_door#profile_index"
    # NightscoutKit writes profiles to the singular path and reads them from
    # the plural one (`NightscoutClient.swift`), so Loop and every follower
    # built on that kit need both spellings of the same collection.
    get    "profiles",         to: "write_door#profile_index"
    post   "profile",          to: "write_door#create_profile"
    put    "profile",          to: "write_door#update_profile"
    # Everything else Nightscout answers and we do not: JSON, never an HTML 404.
    match "*path", to: "write_door#not_found", via: :all
  end

  # API v3 at the origin root: the door AndroidAPS uploads through (SPEC §5.16).
  # Declared before the `api/*path` catch-all below, and deliberately **without
  # a `version` route** - nightguard probes `/api/v3/version` here and reads the
  # 404 as "this server is v1, use the compatibility path", which is the
  # fallback that makes it work at an address where the token is not in the
  # path (§5.14). AAPS never asks for it; it reads the version off `status`.
  scope "api/v3", module: "beacon", as: "api_v3", defaults: { format: :json } do
    get "status",       to: "v3_door#site_status"
    get "lastModified", to: "v3_door#last_modified", as: :last_modified

    # One document per request, never an array, and one request per record.
    post "entries",      to: "v3_door#create_entries"
    post "treatments",   to: "v3_door#create_treatments"
    post "devicestatus", to: "v3_door#create_devicestatus"
    post "profile",      to: "v3_door#create_profile"

    # An identifier is a `source_uid` - `sgv-1787303700`, a client's own UUID,
    # `tr-<ms>-meal-bolus` - so it is matched the way the v1 door matches a
    # treatment id, everything up to the next slash.
    patch  "entries/:identifier",    to: "v3_door#update_entry", constraints: { identifier: %r{[^/]+} }
    delete "entries/:identifier",    to: "v3_door#destroy_entry", constraints: { identifier: %r{[^/]+} }
    patch  "treatments/:identifier", to: "v3_door#update_treatment", constraints: { identifier: %r{[^/]+} }
    delete "treatments/:identifier", to: "v3_door#destroy_treatment", constraints: { identifier: %r{[^/]+} }

    # The download half. `history/:from` is v3's delta sync - epoch
    # milliseconds, and `0` on a first connect.
    get "entries/history/:from",      to: "v3_door#entries_history", constraints: { from: /\d+/ }
    get "treatments/history/:from",   to: "v3_door#treatments_history", constraints: { from: /\d+/ }
    get "devicestatus/history/:from", to: "v3_door#devicestatus_history", constraints: { from: /\d+/ }
    get "profile/history/:from",      to: "v3_door#profile_history", constraints: { from: /\d+/ }
    get "entries",    to: "v3_door#entries"
    get "treatments", to: "v3_door#treatments"
    get "profile",    to: "v3_door#profile"
    # A collection with no table behind it: read as an empty list, and a write
    # accepted and dropped rather than refused - a 404 on a create is the one
    # refusal AAPS retries for ever (SPEC §5.16).
    get  "food",      to: "v3_door#food"
    post "food",      to: "v3_door#create_food"
  end

  # Nightscout's modern auth handshake, the one thing a real follower app asks
  # for before it will use anything else (SPEC §5.13). `Beacon::TokenToQuery`
  # has already moved the token out of the path, so the `_` is the token.
  #
  # Then the versions of the API we do not implement at all - the rest of
  # `/api/v2`, and `/api/v3` - and socket.io, which Nightscout serves at the
  # root and a follower app polls before it gives up (seen 2026-08-30).
  scope module: "beacon", defaults: { format: :json } do
    get "api/v2/authorization/request/_", to: "write_door#authorization_request",
        as: "api_v2_authorization_request"
    match "api/*path", to: "write_door#not_found", via: :all, as: "api_fallback"
    match "socket.io/*path", to: "write_door#not_found", via: :all
    match "socket.io", to: "write_door#not_found", via: :all, as: "socket_io"
  end

  # The read door. `Beacon::TokenToQuery` has already rewritten `/b/<token>/…`
  # to `/b/_/…?share_token=<token>` by the time routing sees it, so the token
  # is never in a path Rails would log (SPEC §5.11, §6.6).
  scope "b/_/api/v1", module: "beacon", as: "share_api", defaults: { format: :json } do
    get "status",           to: "read_door#site_status"
    get "experiments/test", to: "read_door#experiments_test"
    get "verifyauth",       to: "read_door#verifyauth"
    get "entries/current",  to: "read_door#entries_current"
    get "entries(/sgv)",    to: "read_door#entries"
    get "treatments",       to: "read_door#treatments_index"
    get "devicestatus",     to: "read_door#devicestatus_index"
    get "profile/current",  to: "read_door#profile_current"
    get "profile",          to: "read_door#profile_index"
    get "profiles",         to: "read_door#profile_index"
    match "*path", to: "read_door#not_found", via: :all
  end

  # The handshake at a share address, and everything else a follower app tries
  # there. Real ones ask for `/api/v2/authorization/request/<token>` and for
  # `/socket.io/` (seen 2026-08-30); the first is answered (SPEC §5.13), and
  # the second - like anything else here - is told so in JSON rather than with
  # an HTML error page (SPEC §5.11).
  # API v3, on the read door only (SPEC §5.15). Two of the three tested
  # follower apps speak it and one of them speaks nothing else.
  scope "b/_/api/v3", module: "beacon", as: "share_api_v3", defaults: { format: :json } do
    get "version",      to: "read_door#v3_version"
    get "entries",      to: "read_door#v3_entries"
    get "treatments",   to: "read_door#v3_treatments"
    get "devicestatus", to: "read_door#v3_devicestatus"
  end

  scope "b/_", module: "beacon", as: "share_root", defaults: { format: :json } do
    get "api/v2/authorization/request/_", to: "read_door#authorization_request",
        as: "authorization_request"
    match "*path", to: "read_door#not_found", via: :all
    # The bare address, which is what a person taps when they are sent one. It
    # is not a page and there is nothing here to serve, but the answer is still
    # ours to give rather than the framework's error page (SPEC §5.11).
    match "", to: "read_door#not_found", via: :all, as: "bare"
  end

  # The pages a link opens. `Beacon::TokenToQuery` has already rewritten
  # `/i/<token>` to `/i/_?link_token=<token>`, so the token is never in a path
  # Rails would log (SPEC §6.6, §8.10).
  get  "i/_",        to: "beacon/invites#show",   as: :invite
  post "i/_/reveal", to: "beacon/invites#reveal", as: :reveal_invite

  # `/s/` is the app that uploads, `/d/` a screen that follows. One controller:
  # the job is the same two values pasted into a settings screen.
  get "s/_", to: "beacon/setup_links#show", as: :upload_setup_link, defaults: { prefix: "s" }
  get "d/_", to: "beacon/setup_links#show", as: :share_setup_link, defaults: { prefix: "d" }
  post ":prefix/_/reveal", to: "beacon/setup_links#reveal", as: :reveal_setup_link,
       constraints: { prefix: /[sd]/ }

  # Active Storage's two routes that take bytes in. Its controllers do not
  # inherit ApplicationController, so no gate stands in front of them, and
  # nothing here uploads straight to storage (SPEC §6.5): both stay shut. This
  # file loads before the engine's, so its match wins, and the reads (the proxy
  # route a photo is served through) are left alone.
  # test/integration/active_storage_routes_test.rb fails if that order changes.
  scope ActiveStorage.routes_prefix do
    shut = ->(_env) { [ 404, { "content-type" => "text/plain" }, [ "Not Found" ] ] }
    match "direct_uploads", to: shut, via: :all
    match "disk/:encoded_token", to: shut, via: :all
  end

  # PWA
  get "manifest" => "rails/pwa#manifest", as: :pwa_manifest
  get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker

  get "up" => "rails/health#show", as: :rails_health_check
end
