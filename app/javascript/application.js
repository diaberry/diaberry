// Configure your import map in config/importmap.rb. Read more: https://github.com/rails/importmap-rails
import "@hotwired/turbo-rails"
import "controllers"

// iOS Safari only applies :active where a touch is being listened for, and the
// app draws its own press now that the grey tap highlight is off (app.css,
// shell). An empty passive listener is the whole switch.
document.addEventListener("touchstart", () => {}, { passive: true })
