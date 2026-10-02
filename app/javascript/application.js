// Configure your import map in config/importmap.rb. Read more: https://github.com/rails/importmap-rails
import "@hotwired/turbo-rails"
import "controllers"

// iOS Safari only applies :active where a touch is being listened for, and the
// app draws its own press now that the grey tap highlight is off (app.css,
// shell). An empty passive listener is the whole switch.
document.addEventListener("touchstart", () => {}, { passive: true })

// A page Turbo has in its cache is drawn twice on a visit: the snapshot at once,
// and the fresh page when the answer arrives. Every tab and the profile come in
// with `view-rise` (app.css), and the browser plays an animation for each
// element it draws — so the page rose, was replaced by itself, and rose again.
// The page that replaces a preview is the one already on screen, so it comes in
// without the class. This lives here and not on a controller because the body
// is swapped between the two draws, and anything on it goes with it.
//
// `turbo:render` is the one place to ask whether what was just drawn was a
// preview: Turbo marks the document for the length of one and clears it before
// the next draw, so by the next `turbo:before-render` it can no longer say.
let previewShown = false
document.addEventListener("turbo:visit", () => { previewShown = false })
document.addEventListener("turbo:render", () => {
  previewShown = document.documentElement.hasAttribute("data-turbo-preview")
})
document.addEventListener("turbo:before-render", (event) => {
  if (!previewShown) return

  event.detail.newBody.querySelectorAll(".view-rise").forEach((el) => el.classList.remove("view-rise"))
})
