import { Controller } from "@hotwired/stimulus"

// Moves the content into the mobile slot while it is shown, i.e. in the
// mobile layout where .mobile-show is displayed, and back into the desktop
// slot otherwise.
export default class extends Controller {
  static targets = ["content", "desktopSlot", "mobileSlot"]

  connect() {
    this.relocate()
  }

  relocate() {
    if (!this.hasContentTarget) return

    const slot = this.#isShown(this.mobileSlotTarget) ? this.mobileSlotTarget : this.desktopSlotTarget
    if (this.contentTarget.parentElement === slot) return

    slot.append(this.contentTarget)
  }

  #isShown(element) {
    return getComputedStyle(element).display !== "none"
  }
}
