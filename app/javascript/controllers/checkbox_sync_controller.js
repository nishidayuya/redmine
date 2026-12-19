import { Controller } from "@hotwired/stimulus"

// Keeps the checkboxes of the same data-checkbox-sync-group in the same
// state, e.g. a checkbox repeated for the desktop and the mobile layouts.
export default class extends Controller {
  static targets = ["checkbox"]

  sync(event) {
    const { checked } = event.target
    const group = event.target.dataset.checkboxSyncGroup
    if (!group) return

    this.checkboxTargets
      .filter((checkbox) => checkbox.dataset.checkboxSyncGroup === group)
      .forEach((checkbox) => {
        checkbox.checked = checked
      })
  }
}
