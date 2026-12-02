import { Controller } from "@hotwired/stimulus"

// Runs the two WebAuthn ceremonies. The server builds the options and does all
// the cryptography; this controller only moves bytes between the browser's
// authenticator and a hidden form field, then submits the form so Rails keeps
// its CSRF token and Turbo redirect.
export default class extends Controller {
  static targets = ["button", "error", "form", "credential", "proof"]
  static values = {
    optionsUrl: String,
    // A registration that a passkey already here has to vouch for: the options of
    // that proof's own ceremony, and what the button says between the two taps.
    proofUrl: String,
    then: { type: String, default: "Now add the new passkey" },
    kind: { type: String, default: "create" },
    pending: { type: String, default: "One moment…" },
    // A form whose answer is a file, not a page (the export). See finishDownload.
    download: { type: Boolean, default: false }
  }

  async start(event) {
    event.preventDefault()
    if (!window.PublicKeyCredential) {
      this.fail("This browser cannot use passkeys. Try Safari, Chrome or Edge.")
      return
    }

    // Its nodes rather than its text, so a button that wears an icon gets the
    // icon back too if the ceremony is cancelled.
    const label = this.hasButtonTarget ? [ ...this.buttonTarget.childNodes ].map((node) => node.cloneNode(true)) : null
    this.busy(true)
    // A new attempt starts clean: the last one's sentence, whether the browser's
    // or one the server rendered, is not about this one.
    if (this.hasErrorTarget) this.errorTarget.hidden = true

    try {
      // The first tap proves it is you, with a passkey already here, and stops:
      // a browser starts a ceremony from a tap, and a second one chained behind
      // the first's fingerprint check would not have one. The button says what
      // the second tap is for, and that one registers.
      if (this.needsProof()) {
        const proof = await navigator.credentials.get({
          publicKey: this.decodeGet(await this.fetchOptions(this.proofUrlValue))
        })
        if (!proof) throw new Error("empty")

        this.proofTarget.value = JSON.stringify(this.encode(proof))
        this.busy(false)
        this.buttonTarget.textContent = this.thenValue
        return
      }

      const options = await this.fetchOptions()
      const credential = this.kindValue === "create"
        ? await navigator.credentials.create({ publicKey: this.decodeCreate(options) })
        : await navigator.credentials.get({ publicKey: this.decodeGet(options) })

      if (!credential) throw new Error("empty")

      this.credentialTarget.value = JSON.stringify(this.encode(credential))
      this.formTarget.requestSubmit()
      if (this.downloadValue) this.finishDownload(label)
    } catch (error) {
      this.busy(false, label)
      this.fail(this.message(error))
    }
  }

  needsProof() {
    return this.hasProofUrlValue && this.proofUrlValue !== "" && this.hasProofTarget && this.proofTarget.value === ""
  }

  async fetchOptions(url = this.optionsUrlValue) {
    const response = await fetch(url, {
      method: "POST",
      headers: {
        "Accept": "application/json",
        "Content-Type": "application/json",
        "X-CSRF-Token": document.querySelector("meta[name=csrf-token]")?.content || ""
      }
    })
    if (!response.ok) throw new Error("options")
    return await response.json()
  }

  // Every other form here ends in a new page, which is what clears the waiting
  // state. A file does not navigate: the page stays and the browser takes the
  // file, so the button would read "Waiting for your device" for good. The
  // device has answered once the form is on its way, so the button gets its
  // label back, and stays off for a moment so a second press does not start a
  // second download.
  finishDownload(label) {
    if (!this.hasButtonTarget || !label) return
    const button = this.buttonTarget
    button.replaceChildren(...label)
    setTimeout(() => { button.disabled = false }, 2000)
  }

  busy(on, label) {
    if (!this.hasButtonTarget) return
    this.buttonTarget.disabled = on
    if (on) this.buttonTarget.textContent = this.pendingValue
    else if (label) this.buttonTarget.replaceChildren(...label)
  }

  fail(text) {
    if (!this.hasErrorTarget) return
    this.errorTarget.textContent = text
    this.errorTarget.hidden = false
  }

  message(error) {
    if (error.name === "NotAllowedError") return "That was cancelled. Try again when you are ready."
    if (error.name === "InvalidStateError") return "This device already has a passkey for Diaberry."
    if (error.name === "SecurityError") return "Passkeys need the address you set as APP_ORIGIN."
    return "That did not work. Try again."
  }

  // ---- encoding helpers -------------------------------------------------

  decodeCreate(options) {
    const publicKey = { ...options }
    publicKey.challenge = this.fromBase64url(options.challenge)
    publicKey.user = { ...options.user, id: this.fromBase64url(options.user.id) }
    if (options.excludeCredentials) {
      publicKey.excludeCredentials = options.excludeCredentials.map((credential) => (
        { ...credential, id: this.fromBase64url(credential.id) }
      ))
    }
    return publicKey
  }

  decodeGet(options) {
    const publicKey = { ...options }
    publicKey.challenge = this.fromBase64url(options.challenge)
    if (options.allowCredentials) {
      publicKey.allowCredentials = options.allowCredentials.map((credential) => (
        { ...credential, id: this.fromBase64url(credential.id) }
      ))
    }
    return publicKey
  }

  encode(credential) {
    const response = credential.response
    const encoded = {
      id: credential.id,
      rawId: this.toBase64url(credential.rawId),
      type: credential.type,
      clientExtensionResults: credential.getClientExtensionResults(),
      response: { clientDataJSON: this.toBase64url(response.clientDataJSON) }
    }

    if (response.attestationObject) {
      encoded.response.attestationObject = this.toBase64url(response.attestationObject)
    } else {
      encoded.response.authenticatorData = this.toBase64url(response.authenticatorData)
      encoded.response.signature = this.toBase64url(response.signature)
      encoded.response.userHandle = response.userHandle ? this.toBase64url(response.userHandle) : null
    }

    return encoded
  }

  fromBase64url(value) {
    const padded = value.replace(/-/g, "+").replace(/_/g, "/")
    const binary = atob(padded + "=".repeat((4 - padded.length % 4) % 4))
    const bytes = new Uint8Array(binary.length)
    for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i)
    return bytes
  }

  toBase64url(buffer) {
    const bytes = new Uint8Array(buffer)
    let binary = ""
    for (let i = 0; i < bytes.length; i++) binary += String.fromCharCode(bytes[i])
    return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "")
  }
}
