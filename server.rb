#!/usr/bin/env ruby

require "webrick"
require "json"
require "securerandom"
require "openssl"
require "time"
require "date"

ROOT = File.expand_path(__dir__)
PUBLIC_DIR = File.join(ROOT, "public")
DATA_DIR = File.join(ROOT, "data")
STORE_FILE = File.join(DATA_DIR, "store.json")
SESSION_SECRET_FILE = File.join(DATA_DIR, ".session_secret")

Dir.mkdir(DATA_DIR) unless Dir.exist?(DATA_DIR)

class JsonStore
  def initialize(path)
    @path = path
    @mutex = Mutex.new
    seed unless File.exist?(@path)
  end

  def read
    @mutex.synchronize { JSON.parse(File.read(@path)) }
  end

  def write(data)
    @mutex.synchronize do
      tmp = "#{@path}.tmp"
      File.write(tmp, JSON.pretty_generate(data))
      File.rename(tmp, @path)
    end
  end

  def update
    @mutex.synchronize do
      data = JSON.parse(File.read(@path))
      result = yield data
      tmp = "#{@path}.tmp"
      File.write(tmp, JSON.pretty_generate(data))
      File.rename(tmp, @path)
      result
    end
  end

  private

  def seed
    File.write(@path, JSON.pretty_generate({
      "users" => [],
      "tasks" => [],
      "sessions" => []
    }))
  end
end

class LiveHub
  def initialize
    @subscribers = Hash.new { |hash, key| hash[key] = [] }
    @mutex = Mutex.new
  end

  def subscribe(user_id, queue)
    @mutex.synchronize { @subscribers[user_id] << queue }
  end

  def unsubscribe(user_id, queue)
    @mutex.synchronize { @subscribers[user_id].delete(queue) }
  end

  def publish(user_id, event)
    queues = @mutex.synchronize { @subscribers[user_id].dup }
    queues.each { |queue| queue << event }
  end
end

class TaskApp < WEBrick::HTTPServlet::AbstractServlet
  COOKIE_NAME = "taskflow_session".freeze

  def initialize(server, store, hub, secret)
    super(server)
    @store = store
    @hub = hub
    @secret = secret
  end

  def do_GET(req, res)
    route(req, res)
  end

  def do_POST(req, res)
    route(req, res)
  end

  def do_PATCH(req, res)
    route(req, res)
  end

  def do_DELETE(req, res)
    route(req, res)
  end

  private

  def route(req, res)
    case [req.request_method, req.path]
    when ["POST", "/api/register"]
      register(req, res)
    when ["POST", "/api/login"]
      login(req, res)
    when ["POST", "/api/logout"]
      logout(req, res)
    when ["GET", "/api/me"]
      me(req, res)
    when ["GET", "/api/tasks"]
      list_tasks(req, res)
    when ["POST", "/api/tasks"]
      create_task(req, res)
    when ["GET", "/api/events"]
      events(req, res)
    else
      if req.path =~ %r{\A/api/tasks/([^/]+)\z}
        task_route(req, res, Regexp.last_match(1))
      else
        json(res, 404, { error: "Route not found" })
      end
    end
  rescue JSON::ParserError
    json(res, 400, { error: "Invalid JSON" })
  rescue StandardError => error
    warn "#{error.class}: #{error.message}\n#{error.backtrace&.first(5)&.join("\n")}"
    json(res, 500, { error: "Server error" })
  end

  def task_route(req, res, id)
    case req.request_method
    when "PATCH"
      update_task(req, res, id)
    when "DELETE"
      delete_task(req, res, id)
    else
      json(res, 405, { error: "Method not allowed" })
    end
  end

  def register(req, res)
    body = read_json(req)
    name = clean(body["name"])
    email = clean(body["email"]).downcase
    password = body["password"].to_s

    return json(res, 422, { error: "Name, email, and password are required" }) if name.empty? || email.empty? || password.empty?
    return json(res, 422, { error: "Password must be at least 8 characters" }) if password.length < 8
    return json(res, 422, { error: "Enter a valid email address" }) unless email.include?("@")

    user = nil
    session = nil
    @store.update do |data|
      if data["users"].any? { |existing| existing["email"] == email }
        return json(res, 409, { error: "An account with that email already exists" })
      end

      user = {
        "id" => SecureRandom.uuid,
        "name" => name,
        "email" => email,
        "password" => password_hash(password),
        "created_at" => now
      }
      data["users"] << user
      session = create_session(data, user["id"])
    end

    set_session_cookie(res, session)
    json(res, 201, { user: public_user(user) })
  end

  def login(req, res)
    body = read_json(req)
    email = clean(body["email"]).downcase
    password = body["password"].to_s
    user = nil
    session = nil

    @store.update do |data|
      user = data["users"].find { |candidate| candidate["email"] == email }
      return json(res, 401, { error: "Email or password is incorrect" }) unless user && password_valid?(password, user["password"])

      session = create_session(data, user["id"])
    end

    set_session_cookie(res, session)
    json(res, 200, { user: public_user(user) })
  end

  def logout(req, res)
    session = current_session(req)
    @store.update { |data| data["sessions"].reject! { |item| item["id"] == session["id"] } } if session
    expire_session_cookie(res)
    json(res, 200, { ok: true })
  end

  def me(req, res)
    user = require_user(req, res)
    return unless user

    json(res, 200, { user: public_user(user) })
  end

  def list_tasks(req, res)
    user = require_user(req, res)
    return unless user

    tasks = @store.read["tasks"].select { |task| task["user_id"] == user["id"] }
    json(res, 200, { tasks: sort_tasks(tasks) })
  end

  def create_task(req, res)
    user = require_user(req, res)
    return unless user

    body = read_json(req)
    title = clean(body["title"])
    return json(res, 422, { error: "Task title is required" }) if title.empty?

    task = {
      "id" => SecureRandom.uuid,
      "user_id" => user["id"],
      "title" => title,
      "description" => clean(body["description"]),
      "status" => normalize_status(body["status"]),
      "priority" => normalize_priority(body["priority"]),
      "due_date" => normalize_due_date(body["due_date"]),
      "created_at" => now,
      "updated_at" => now
    }

    @store.update { |data| data["tasks"] << task }
    broadcast(user["id"], "created", task)
    json(res, 201, { task: task })
  end

  def update_task(req, res, id)
    user = require_user(req, res)
    return unless user

    body = read_json(req)
    task = nil
    @store.update do |data|
      task = data["tasks"].find { |item| item["id"] == id && item["user_id"] == user["id"] }
      return json(res, 404, { error: "Task not found" }) unless task

      task["title"] = clean(body["title"]) if body.key?("title")
      task["description"] = clean(body["description"]) if body.key?("description")
      task["status"] = normalize_status(body["status"]) if body.key?("status")
      task["priority"] = normalize_priority(body["priority"]) if body.key?("priority")
      task["due_date"] = normalize_due_date(body["due_date"]) if body.key?("due_date")
      task["updated_at"] = now
      return json(res, 422, { error: "Task title is required" }) if task["title"].empty?
    end

    broadcast(user["id"], "updated", task)
    json(res, 200, { task: task })
  end

  def delete_task(req, res, id)
    user = require_user(req, res)
    return unless user

    deleted = nil
    @store.update do |data|
      deleted = data["tasks"].find { |item| item["id"] == id && item["user_id"] == user["id"] }
      return json(res, 404, { error: "Task not found" }) unless deleted

      data["tasks"].delete(deleted)
    end

    broadcast(user["id"], "deleted", { "id" => id })
    json(res, 200, { ok: true })
  end

  def events(req, res)
    user = require_user(req, res)
    return unless user

    queue = Queue.new
    @hub.subscribe(user["id"], queue)
    res.status = 200
    res["Content-Type"] = "text/event-stream"
    res["Cache-Control"] = "no-cache"
    res["Connection"] = "keep-alive"
    res.chunked = true

    res.body = proc do |out|
      out.write("event: ready\ndata: {}\n\n")
      loop do
        begin
          event = queue.pop(true)
          out.write("event: #{event[:type]}\ndata: #{JSON.generate(event[:payload])}\n\n")
        rescue ThreadError
          out.write(": heartbeat\n\n")
          sleep 15
        end
      end
    rescue IOError, Errno::EPIPE
      @hub.unsubscribe(user["id"], queue)
    ensure
      @hub.unsubscribe(user["id"], queue)
    end
  end

  def require_user(req, res)
    session = current_session(req)
    return json(res, 401, { error: "Please sign in" }) unless session

    user = @store.read["users"].find { |item| item["id"] == session["user_id"] }
    return json(res, 401, { error: "Please sign in" }) unless user

    user
  end

  def current_session(req)
    raw = req.cookies.find { |cookie| cookie.name == COOKIE_NAME }&.value
    return nil unless raw

    id, signature = raw.split(".", 2)
    return nil unless id && secure_compare(signature.to_s, sign(id))

    session = @store.read["sessions"].find { |item| item["id"] == id }
    return nil unless session
    return nil if Time.parse(session["expires_at"]) < Time.now

    session
  rescue ArgumentError
    nil
  end

  def create_session(data, user_id)
    session = {
      "id" => SecureRandom.hex(32),
      "user_id" => user_id,
      "created_at" => now,
      "expires_at" => (Time.now + 60 * 60 * 24 * 14).utc.iso8601
    }
    data["sessions"].reject! { |item| Time.parse(item["expires_at"]) < Time.now rescue false }
    data["sessions"] << session
    session
  end

  def set_session_cookie(res, session)
    value = "#{session["id"]}.#{sign(session["id"])}"
    expires = Time.parse(session["expires_at"]).httpdate
    res["Set-Cookie"] = "#{COOKIE_NAME}=#{value}; Path=/; Expires=#{expires}; HttpOnly; SameSite=Strict"
  end

  def expire_session_cookie(res)
    res["Set-Cookie"] = "#{COOKIE_NAME}=; Path=/; Expires=#{Time.at(0).httpdate}; HttpOnly; SameSite=Strict"
  end

  def sign(value)
    OpenSSL::HMAC.hexdigest("SHA256", @secret, value)
  end

  def password_hash(password)
    salt = SecureRandom.hex(16)
    digest = OpenSSL::PKCS5.pbkdf2_hmac(password, salt, 30_000, 32, "sha256").unpack1("H*")
    "pbkdf2_sha256$30000$#{salt}$#{digest}"
  end

  def password_valid?(password, stored)
    _algorithm, iterations, salt, digest = stored.to_s.split("$")
    test = OpenSSL::PKCS5.pbkdf2_hmac(password, salt, iterations.to_i, 32, "sha256").unpack1("H*")
    secure_compare(test, digest)
  end

  def secure_compare(a, b)
    return false unless a && b && a.bytesize == b.bytesize

    a.bytes.zip(b.bytes).reduce(0) { |memo, pair| memo | (pair[0] ^ pair[1]) }.zero?
  end

  def read_json(req)
    return {} if req.body.nil? || req.body.empty?

    JSON.parse(req.body)
  end

  def json(res, status, payload)
    res.status = status
    res["Content-Type"] = "application/json"
    res.body = JSON.generate(payload)
    nil
  end

  def public_user(user)
    user.slice("id", "name", "email", "created_at")
  end

  def clean(value)
    value.to_s.strip[0, 1_000] || ""
  end

  def normalize_status(value)
    %w[todo doing done].include?(value.to_s) ? value.to_s : "todo"
  end

  def normalize_priority(value)
    %w[low medium high].include?(value.to_s) ? value.to_s : "medium"
  end

  def normalize_due_date(value)
    text = value.to_s.strip
    return "" if text.empty?

    Date.parse(text).iso8601
  rescue ArgumentError
    ""
  end

  def sort_tasks(tasks)
    rank = { "high" => 0, "medium" => 1, "low" => 2 }
    tasks.sort_by { |task| [task["status"] == "done" ? 1 : 0, task["due_date"].to_s.empty? ? "9999-12-31" : task["due_date"], rank[task["priority"]] || 3, task["created_at"]] }
  end

  def broadcast(user_id, type, task)
    @hub.publish(user_id, { type: "tasks", payload: { action: type, task: task } })
  end

  def now
    Time.now.utc.iso8601
  end
end

unless {}.respond_to?(:slice)
  class Hash
    def slice(*keys)
      keys.each_with_object({}) { |key, result| result[key] = self[key] if key?(key) }
    end
  end
end

unless File.exist?(SESSION_SECRET_FILE)
  File.write(SESSION_SECRET_FILE, SecureRandom.hex(64))
end

port = Integer(ENV.fetch("PORT", "4567"))
store = JsonStore.new(STORE_FILE)
hub = LiveHub.new
secret = File.read(SESSION_SECRET_FILE).strip

server = WEBrick::HTTPServer.new(
  BindAddress: "127.0.0.1",
  Port: port,
  DocumentRoot: PUBLIC_DIR,
  AccessLog: [],
  Logger: WEBrick::Log.new($stderr, WEBrick::Log::WARN)
)

server.mount "/api", TaskApp, store, hub, secret

trap("INT") { server.shutdown }
trap("TERM") { server.shutdown }

puts "TaskFlow is running at http://localhost:#{port}"
server.start
