Rails.application.routes.draw do
  root "diary#show"

  # Onboarding is the only reachable surface until an account exists (SPEC §6.1).
  resource :onboarding, only: [ :show, :update ], controller: "onboarding"

  resource :session, only: [ :new, :create, :destroy ] do
    post :options, on: :collection
  end

  resources :passkeys, only: [ :create, :update, :destroy ] do
    post :options, on: :collection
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

  resource  :diary, only: :show, controller: "diary"
  resources :days,  only: :show, param: :date, constraints: { date: /\d{4}-\d{2}-\d{2}/ }

  resources :day_tags, only: [ :create ] do
    delete "", on: :collection, action: :destroy
  end

  resource :patterns, only: :show, controller: "patterns"
  resource :therapy, only: :show, controller: "therapy"

  # /appointment reads better than /appointment_desk; the helper keeps the
  # longer name because `appointment_path` already belongs to a filed visit.
  get "appointment" => "appointment_desk#show", as: :appointment_desk
  resources :questions, only: [ :create, :update, :destroy ] do
    patch :move, on: :member
  end
  # No :update — a filed visit is frozen, note included (APPOINTMENTS-2.0.md §8.3).
  resources :appointments, only: [ :create, :show, :destroy ]

  resources :reports, only: [ :index, :new, :create, :show, :destroy ]

  resource :profile, only: [ :show, :update ], controller: "profile"
  resource :nightscout_connection, only: [ :update ], controller: "nightscout_connection" do
    post :refresh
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
    post :json
  end
  resource :account, only: [ :destroy ], controller: "account"
  resources :tags, only: [ :create, :destroy ]

  # The X on the install banner. A DELETE, because dismissing it removes
  # something (SPEC §7.5); the cadence it writes lives in a cookie, not a row.
  resource :install_banner, only: [ :destroy ], controller: "install_banner"

  # PWA
  get "manifest" => "rails/pwa#manifest", as: :pwa_manifest
  get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker

  get "up" => "rails/health#show", as: :rails_health_check
end
