const state = {
  user: null,
  tasks: [],
  mode: "login",
  filter: "all",
  search: "",
  events: null
};

const els = {
  authView: document.querySelector("#authView"),
  workspace: document.querySelector("#workspace"),
  authForm: document.querySelector("#authForm"),
  authMessage: document.querySelector("#authMessage"),
  authSubmit: document.querySelector("#authSubmit"),
  loginTab: document.querySelector("#loginTab"),
  registerTab: document.querySelector("#registerTab"),
  registerOnly: document.querySelector(".register-only"),
  welcomeTitle: document.querySelector("#welcomeTitle"),
  logoutButton: document.querySelector("#logoutButton"),
  taskForm: document.querySelector("#taskForm"),
  taskMessage: document.querySelector("#taskMessage"),
  taskSubmit: document.querySelector("#taskSubmit"),
  formTitle: document.querySelector("#formTitle"),
  cancelEdit: document.querySelector("#cancelEdit"),
  taskColumns: document.querySelector("#taskColumns"),
  searchInput: document.querySelector("#searchInput"),
  liveStatus: document.querySelector("#liveStatus"),
  totalCount: document.querySelector("#totalCount"),
  doingCount: document.querySelector("#doingCount"),
  doneCount: document.querySelector("#doneCount"),
  highCount: document.querySelector("#highCount"),
  template: document.querySelector("#taskCardTemplate")
};

const labels = {
  todo: "To do",
  doing: "Doing",
  done: "Done",
  low: "Low",
  medium: "Medium",
  high: "High"
};

async function api(path, options = {}) {
  const response = await fetch(path, {
    headers: { "Content-Type": "application/json", ...(options.headers || {}) },
    credentials: "same-origin",
    ...options
  });
  const payload = await response.json().catch(() => ({}));
  if (!response.ok) throw new Error(payload.error || "Something went wrong");
  return payload;
}

function setAuthMode(mode) {
  state.mode = mode;
  els.loginTab.classList.toggle("active", mode === "login");
  els.registerTab.classList.toggle("active", mode === "register");
  els.registerOnly.hidden = mode !== "register";
  els.authSubmit.textContent = mode === "login" ? "Sign in" : "Create account";
  els.authMessage.textContent = "";
  els.authForm.password.autocomplete = mode === "login" ? "current-password" : "new-password";
}

function showAuth() {
  els.authView.hidden = false;
  els.workspace.hidden = true;
  stopEvents();
}

function showWorkspace() {
  els.authView.hidden = true;
  els.workspace.hidden = false;
  els.welcomeTitle.textContent = `${state.user.name.split(" ")[0] || "Today"}’s work`;
  startEvents();
}

async function bootstrap() {
  try {
    const { user } = await api("/api/me");
    state.user = user;
    const { tasks } = await api("/api/tasks");
    state.tasks = tasks;
    showWorkspace();
    render();
  } catch {
    showAuth();
  }
}

async function handleAuth(event) {
  event.preventDefault();
  els.authMessage.textContent = "";
  const form = new FormData(els.authForm);
  const body = {
    name: form.get("name"),
    email: form.get("email"),
    password: form.get("password")
  };

  try {
    const path = state.mode === "login" ? "/api/login" : "/api/register";
    const { user } = await api(path, { method: "POST", body: JSON.stringify(body) });
    state.user = user;
    state.tasks = (await api("/api/tasks")).tasks;
    els.authForm.reset();
    showWorkspace();
    render();
  } catch (error) {
    els.authMessage.textContent = error.message;
  }
}

async function logout() {
  await api("/api/logout", { method: "POST", body: "{}" }).catch(() => null);
  state.user = null;
  state.tasks = [];
  showAuth();
}

async function saveTask(event) {
  event.preventDefault();
  els.taskMessage.textContent = "";
  const form = new FormData(els.taskForm);
  const id = form.get("id");
  const body = {
    title: form.get("title"),
    description: form.get("description"),
    status: form.get("status"),
    priority: form.get("priority"),
    due_date: form.get("due_date")
  };

  try {
    if (id) {
      const { task } = await api(`/api/tasks/${id}`, { method: "PATCH", body: JSON.stringify(body) });
      upsertTask(task);
    } else {
      const { task } = await api("/api/tasks", { method: "POST", body: JSON.stringify(body) });
      upsertTask(task);
    }
    resetTaskForm();
    render();
  } catch (error) {
    els.taskMessage.textContent = error.message;
  }
}

async function updateStatus(task, status) {
  const { task: updated } = await api(`/api/tasks/${task.id}`, {
    method: "PATCH",
    body: JSON.stringify({ status })
  });
  upsertTask(updated);
  render();
}

async function deleteTask(task) {
  if (!confirm(`Delete "${task.title}"?`)) return;
  await api(`/api/tasks/${task.id}`, { method: "DELETE" });
  state.tasks = state.tasks.filter((item) => item.id !== task.id);
  render();
}

function editTask(task) {
  els.taskForm.id.value = task.id;
  els.taskForm.title.value = task.title;
  els.taskForm.description.value = task.description || "";
  els.taskForm.status.value = task.status;
  els.taskForm.priority.value = task.priority;
  els.taskForm.due_date.value = task.due_date || "";
  els.formTitle.textContent = "Update task";
  els.taskSubmit.textContent = "Save changes";
  els.cancelEdit.hidden = false;
  els.taskForm.scrollIntoView({ behavior: "smooth", block: "start" });
}

function resetTaskForm() {
  els.taskForm.reset();
  els.taskForm.id.value = "";
  els.taskForm.priority.value = "medium";
  els.formTitle.textContent = "Create task";
  els.taskSubmit.textContent = "Add task";
  els.cancelEdit.hidden = true;
  els.taskMessage.textContent = "";
}

function upsertTask(task) {
  const index = state.tasks.findIndex((item) => item.id === task.id);
  if (index >= 0) state.tasks[index] = task;
  else state.tasks.push(task);
}

function render() {
  const counts = {
    total: state.tasks.length,
    doing: state.tasks.filter((task) => task.status === "doing").length,
    done: state.tasks.filter((task) => task.status === "done").length,
    high: state.tasks.filter((task) => task.priority === "high").length
  };
  els.totalCount.textContent = counts.total;
  els.doingCount.textContent = counts.doing;
  els.doneCount.textContent = counts.done;
  els.highCount.textContent = counts.high;

  const visible = filteredTasks();
  els.taskColumns.innerHTML = "";
  ["todo", "doing", "done"].forEach((status) => {
    const tasks = visible.filter((task) => task.status === status);
    const column = document.createElement("section");
    column.className = "column";
    column.innerHTML = `<h2><span>${labels[status]}</span><span>${tasks.length}</span></h2>`;
    const list = document.createElement("div");
    list.className = "column-list";
    tasks.forEach((task) => list.appendChild(renderCard(task)));
    if (!tasks.length) {
      const empty = document.createElement("div");
      empty.className = "empty-state";
      empty.textContent = "No tasks here";
      list.appendChild(empty);
    }
    column.appendChild(list);
    els.taskColumns.appendChild(column);
  });
}

function filteredTasks() {
  const query = state.search.trim().toLowerCase();
  return state.tasks
    .filter((task) => state.filter === "all" || task.status === state.filter)
    .filter((task) => !query || `${task.title} ${task.description}`.toLowerCase().includes(query))
    .sort((a, b) => {
      const doneA = a.status === "done" ? 1 : 0;
      const doneB = b.status === "done" ? 1 : 0;
      if (doneA !== doneB) return doneA - doneB;
      return dueValue(a).localeCompare(dueValue(b)) || priorityRank(a) - priorityRank(b);
    });
}

function renderCard(task) {
  const node = els.template.content.firstElementChild.cloneNode(true);
  node.querySelector("h3").textContent = task.title;
  node.querySelector(".task-description").textContent = task.description || "";
  node.querySelector(".status-badge").textContent = labels[task.status];
  node.querySelector(".priority-dot").classList.add(task.priority);
  node.querySelector(".due-date").textContent = task.due_date ? `Due ${formatDate(task.due_date)}` : "No due date";
  node.querySelector(".updated-at").textContent = `Updated ${relativeDate(task.updated_at)}`;
  node.querySelector(".complete-task").disabled = task.status === "done";
  node.querySelector(".complete-task").addEventListener("click", () => updateStatus(task, "done"));
  node.querySelector(".edit-task").addEventListener("click", () => editTask(task));
  node.querySelector(".delete-task").addEventListener("click", () => deleteTask(task));
  return node;
}

function priorityRank(task) {
  return { high: 0, medium: 1, low: 2 }[task.priority] ?? 3;
}

function dueValue(task) {
  return task.due_date || "9999-12-31";
}

function formatDate(value) {
  return new Intl.DateTimeFormat(undefined, { month: "short", day: "numeric", year: "numeric" }).format(new Date(`${value}T00:00:00`));
}

function relativeDate(value) {
  const diff = Date.now() - new Date(value).getTime();
  const minutes = Math.max(1, Math.round(diff / 60000));
  if (minutes < 60) return `${minutes}m ago`;
  const hours = Math.round(minutes / 60);
  if (hours < 24) return `${hours}h ago`;
  return `${Math.round(hours / 24)}d ago`;
}

function startEvents() {
  stopEvents();
  els.liveStatus.textContent = "Connecting";
  els.liveStatus.classList.remove("connected");
  state.events = new EventSource("/api/events");
  state.events.addEventListener("ready", () => {
    els.liveStatus.textContent = "Live";
    els.liveStatus.classList.add("connected");
  });
  state.events.addEventListener("tasks", (event) => {
    const payload = JSON.parse(event.data);
    if (payload.action === "deleted") {
      state.tasks = state.tasks.filter((task) => task.id !== payload.task.id);
    } else {
      upsertTask(payload.task);
    }
    render();
  });
  state.events.onerror = () => {
    els.liveStatus.textContent = "Reconnecting";
    els.liveStatus.classList.remove("connected");
  };
}

function stopEvents() {
  if (state.events) state.events.close();
  state.events = null;
}

els.loginTab.addEventListener("click", () => setAuthMode("login"));
els.registerTab.addEventListener("click", () => setAuthMode("register"));
els.authForm.addEventListener("submit", handleAuth);
els.logoutButton.addEventListener("click", logout);
els.taskForm.addEventListener("submit", saveTask);
els.cancelEdit.addEventListener("click", resetTaskForm);
els.searchInput.addEventListener("input", (event) => {
  state.search = event.target.value;
  render();
});

document.querySelectorAll(".filter").forEach((button) => {
  button.addEventListener("click", () => {
    document.querySelectorAll(".filter").forEach((item) => item.classList.remove("active"));
    button.classList.add("active");
    state.filter = button.dataset.filter;
    render();
  });
});

setAuthMode("login");
bootstrap();
