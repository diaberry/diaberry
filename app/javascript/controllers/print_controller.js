import { Controller } from "@hotwired/stimulus"

// Save as PDF and Print are the same thing: the print stylesheet is the PDF
// (PLAN §8.7).
export default class extends Controller {
  run() {
    window.print()
  }
}
