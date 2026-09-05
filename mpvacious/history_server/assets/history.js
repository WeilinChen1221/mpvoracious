const recordsEl = document.querySelector("#records");
const filtersEl = document.querySelector("#filters");
const statusFilter = document.querySelector("#status-filter");
const sourceFilter = document.querySelector("#source-filter");
const subtitleFilter = document.querySelector("#subtitle-filter");
const profileFilter = document.querySelector("#profile-filter");
const noteFilter = document.querySelector("#note-filter");
const clearFiltersButton = document.querySelector("#clear-filters");
const clearDoneButton = document.querySelector("#clear-done");
const clearAllButton = document.querySelector("#clear-all");
const statusLabels = {
  pending_note: "Waiting for note",
  matched_note: "Sending media",
  media_done: "Media ready",
  media_failed: "Media failed",
};
let requestSerial = 0;
let filterTimer = null;

function selectedValues(select) {
  return Array.from(select.selectedOptions, (option) => option.value);
}

function filtersAreActive() {
  return selectedValues(statusFilter).length > 0
    || selectedValues(profileFilter).length > 0
    || sourceFilter.value.trim() !== ""
    || subtitleFilter.value.trim() !== ""
    || noteFilter.value.trim() !== "";
}

function updateClearFiltersButton() {
  const active = filtersAreActive();
  clearFiltersButton.disabled = !active;
  clearFiltersButton.title = active ? "Clear all filters" : "No filters applied";
}

function queryParams() {
  const params = new URLSearchParams();
  for (const status of selectedValues(statusFilter)) params.append("status", status);
  for (const profile of selectedValues(profileFilter)) params.append("profile", profile);
  if (sourceFilter.value.trim()) params.set("source_info", sourceFilter.value.trim());
  if (subtitleFilter.value.trim()) params.set("subtitle", subtitleFilter.value.trim());
  if (noteFilter.value.trim()) params.set("note_id", noteFilter.value.trim());
  return params;
}

function text(value) {
  return value === null || value === undefined || value === "" ? "-" : String(value);
}

function formatTime(seconds) {
  if (typeof seconds !== "number") return text(seconds);
  const minutes = Math.floor(seconds / 60);
  const rest = Math.max(0, seconds - minutes * 60).toFixed(2).padStart(5, "0");
  return `${minutes}:${rest}`;
}

function statusDetail(record) {
  const wrapper = document.createElement("span");
  wrapper.className = "status";
  wrapper.dataset.status = record.status;
  const dot = document.createElement("span");
  dot.className = "status-dot";
  dot.setAttribute("aria-hidden", "true");
  const label = document.createElement("span");
  label.textContent = statusLabels[record.status] || record.status;
  wrapper.append(dot, label);
  return wrapper;
}

function isolatedSentence(value) {
  const sentence = document.createElement("p");
  sentence.className = "sentence";
  // Yomitan's default sentence scan ignores block layout and can otherwise
  // continue into metadata or the next record when a subtitle has no final
  // punctuation. An open shadow root is still scannable, but bounds the
  // extracted {sentence} to this Mining History Record.
  const root = sentence.attachShadow({mode: "open"});
  const content = document.createElement("span");
  content.textContent = value;
  root.append(content);
  return sentence;
}

function metadata(record) {
  return [
    ["Status", statusDetail(record)],
    ["Source Info", record.source_info],
    ["Linked Anki Notes", record.linked_note_ids && record.linked_note_ids.length ? record.linked_note_ids.join(", ") : null],
    ["Error", record.error],
    ["File", record.filename],
    ["Capture Profile", record.profile],
    ["Range", `${formatTime(record.start_time)} - ${formatTime(record.end_time)}`],
  ];
}

function render(records) {
  recordsEl.replaceChildren();
  const doneCount = records.filter((record) => record.status === "media_done").length;
  clearDoneButton.disabled = doneCount === 0;
  clearDoneButton.title = doneCount === 0 ? "No visible completed records to clear" : "Clear completed records";
  clearAllButton.disabled = records.length === 0;
  clearAllButton.title = records.length === 0 ? "No visible records" : "Clear all mining records";
  if (!records.length) {
    const empty = document.createElement("p");
    empty.className = "empty";
    empty.textContent = "No mining records match the current filters.";
    recordsEl.append(empty);
    return;
  }
  for (const record of records) {
    const article = document.createElement("article");
    article.dataset.status = record.status;
    article.append(isolatedSentence(record.sentence));
    if (record.secondary) {
      const secondary = document.createElement("p");
      secondary.className = "secondary";
      secondary.textContent = record.secondary;
      article.append(secondary);
    }
    const list = document.createElement("dl");
    for (const [label, value] of metadata(record)) {
      const term = document.createElement("dt");
      term.textContent = label;
      const detail = document.createElement("dd");
      if (value instanceof Node) detail.append(value);
      else detail.textContent = text(value);
      list.append(term, detail);
    }
    article.append(list);
    const actions = document.createElement("div");
    actions.className = "record-actions";
    const previewButton = document.createElement("button");
    previewButton.type = "button";
    previewButton.textContent = "Preview";
    previewButton.addEventListener("click", async () => {
      await fetch(`/api/records/${encodeURIComponent(record.id)}/preview`, {method: "POST"});
    });
    actions.append(previewButton);
    if (record.linked_note_count > 0) {
      const resend = document.createElement("button");
      resend.type = "button";
      resend.textContent = "Resend Media";
      resend.disabled = record.status === "matched_note" || record.media_work_active === true;
      resend.title = resend.disabled ? "Media delivery is already queued or running" : "Replace audio and image fields on every linked note";
      resend.addEventListener("click", async () => {
        resend.disabled = true;
        await fetch(`/api/records/${encodeURIComponent(record.id)}/resend`, {method: "POST"});
        await load();
      });
      actions.append(resend);
    }
    const deleteButton = document.createElement("button");
    deleteButton.type = "button";
    deleteButton.textContent = "Delete";
    deleteButton.addEventListener("click", async () => {
      if (!confirm("Delete this mining record?")) return;
      await fetch(`/api/records/${encodeURIComponent(record.id)}`, {method: "DELETE"});
      await load();
    });
    actions.append(deleteButton);
    article.append(actions);
    recordsEl.append(article);
  }
}

function updateProfiles(profiles) {
  const selected = new Set(selectedValues(profileFilter));
  profileFilter.replaceChildren();
  for (const profile of profiles || []) {
    const option = document.createElement("option");
    option.value = profile;
    option.textContent = profile;
    option.selected = selected.has(profile);
    profileFilter.append(option);
  }
}

async function load() {
  const serial = ++requestSerial;
  const params = queryParams();
  const response = await fetch(`/api/records?${params.toString()}`);
  if (!response.ok || serial !== requestSerial) return;
  const payload = await response.json();
  if (serial !== requestSerial) return;
  updateProfiles(payload.profiles);
  render(payload.records || []);
}

function scheduleFilteredLoad() {
  clearTimeout(filterTimer);
  updateClearFiltersButton();
  requestSerial += 1;
  render([]);
  filterTimer = setTimeout(() => load(), 180);
}

filtersEl.addEventListener("input", scheduleFilteredLoad);
filtersEl.addEventListener("change", scheduleFilteredLoad);
filtersEl.addEventListener("submit", (event) => event.preventDefault());
clearFiltersButton.addEventListener("click", () => {
  statusFilter.selectedIndex = -1;
  profileFilter.selectedIndex = -1;
  sourceFilter.value = "";
  subtitleFilter.value = "";
  noteFilter.value = "";
  updateClearFiltersButton();
  load();
});
clearDoneButton.addEventListener("click", async () => {
  if (clearDoneButton.disabled || !confirm("Clear all completed mining records?")) return;
  await fetch("/api/records/clear-done", {method: "POST"});
  await load();
});
clearAllButton.addEventListener("click", async () => {
  if (clearAllButton.disabled || !confirm("Clear all mining records?")) return;
  await fetch("/api/records/clear-all", {method: "POST"});
  await load();
});
updateClearFiltersButton();
load();
setInterval(() => load(), 3000);
