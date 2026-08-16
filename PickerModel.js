.pragma library

function text(value) {
  return String(value === undefined || value === null ? "" : value)
}

function normalized(value) {
  return text(value).trim().toLowerCase()
}

function parseResponse(raw) {
  try {
    var value = JSON.parse(text(raw))
    if (!value || typeof value !== "object")
      return { ok: false, error: "The 1Password helper returned invalid data.", items: [] }

    var rows = Array.isArray(value.items) ? value.items : []
    var fields = Array.isArray(value.fields) ? value.fields : []
    return {
      ok: value.ok === true,
      error: text(value.error),
      message: text(value.message),
      needsConfiguration: value.needsConfiguration === true,
      configured: value.configured === true,
      accountName: text(value.accountName),
      username: text(value.username),
      items: rows,
      fields: fields
    }
  } catch (error) {
    return { ok: false, error: "The 1Password helper returned invalid data.", items: [] }
  }
}

function filterItems(items, query, limit) {
  var source = Array.isArray(items) ? items : []
  var needle = normalized(query)
  var max = Math.max(1, Number(limit) || 100)
  var out = []

  for (var i = 0; i < source.length && out.length < max; i++) {
    var item = source[i] || {}
    var title = text(item.title)
    var username = text(item.username)
    var vault = text(item.vault)
    var domain = text(item.domain)
    var searchable = normalized(title + " " + username + " " + vault + " " + domain)
    if (needle && searchable.indexOf(needle) === -1) continue

    out.push({
      itemId: text(item.id),
      vaultId: text(item.vaultId),
      title: title || "Untitled login",
      username: username,
      vault: vault,
      domain: domain,
      url: text(item.url)
    })
  }

  return out
}

function subtitle(item) {
  if (!item) return ""
  var parts = []
  if (text(item.username)) parts.push(text(item.username))
  if (text(item.domain)) parts.push(text(item.domain))
  if (text(item.vault)) parts.push(text(item.vault))
  return parts.join("  ·  ")
}
