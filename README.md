# TaskFlow

TaskFlow is a full-stack task management web application built with Ruby standard libraries and plain HTML, CSS, and JavaScript. It includes account creation, login, task CRUD, per-user authorization, persistent local storage, live task updates through server-sent events, and a responsive web/mobile interface.

## Run

```sh
ruby server.rb
```

Open http://localhost:4567 in your browser.

## Features

- User authentication with signed HTTP-only session cookies
- Password hashing with PBKDF2
- Create, read, update, and delete tasks
- Per-user task authorization
- Task status, priority, due date, description, search, and filters
- Real-time updates with Server-Sent Events
- Responsive dashboard for desktop and mobile screens
- JSON file persistence in `data/store.json`

## API

- `POST /api/register`
- `POST /api/login`
- `POST /api/logout`
- `GET /api/me`
- `GET /api/tasks`
- `POST /api/tasks`
- `PATCH /api/tasks/:id`
- `DELETE /api/tasks/:id`
- `GET /api/events`
