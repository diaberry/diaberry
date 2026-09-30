module Therapy
  # The user's own preset groups (SPEC §8.11.5).
  #
  # Trio's Adjustments screen lives on its home screen rather than under
  # Settings, and its contents are objects the user built — so this section is
  # not a fixed list, and adding to it is adding a row to a table.
  #
  # **Neither adding nor removing a preset writes a timeline entry.** The
  # timeline is a record of settings changing, and a preset that has never run
  # has changed nothing. It is worth revisiting: a preset is part of the
  # behaviour the loop has available, and the timeline would otherwise never
  # show that Sleep was created.
  class PresetsController < ApplicationController
    include TherapySheet

    def create
      template = @sheet.tree.preset_template(params[:kind])
      name = params[:name].to_s.strip

      # Back to the naming step rather than an error: the only way to get here
      # without a name is to submit the field empty, and the answer to that is
      # the field again.
      return redirect_to therapy_path(naming_again) if template.nil? || name.blank?

      preset = Therapy::Preset.transaction do
        @sheet.presets.create!(kind: template.kind, name: name, position: next_position)
                     .tap { Therapy::Seed.fill_preset(it) }
      end

      # Arrives open: it has just been named, and filling it in is the next thing.
      redirect_to therapy_path(back_params.merge(fold: "preset-#{preset.id}"))
    end

    # Its settings go with it: they belong to the object the user built, and
    # the object is gone.
    def destroy
      preset = @sheet.presets.find_by(id: params[:id])
      raise ActionController::RoutingError, "Not Found" if preset.nil?

      preset.destroy!
      redirect_to therapy_path(back_params)
    end

    private

    def next_position = @sheet.presets.maximum(:position).to_i + 1

    def back_params = @window.to_params.merge(section: params[:section].presence).compact

    def naming_again
      back_params.merge(add: @sheet.tree.preset_template(params[:kind])&.kind || "pick")
    end
  end
end
