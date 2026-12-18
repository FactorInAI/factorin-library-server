# The web server a deployed image runs (bin/rails server). Threads only: one
# process keeps a small server's memory small, and WEB_CONCURRENCY forks more
# where a host has the cores for them.
threads_count = ENV.fetch("RAILS_MAX_THREADS", 5)
threads threads_count, threads_count
workers ENV.fetch("WEB_CONCURRENCY", 0)
port ENV.fetch("PORT", 3000)
pidfile ENV["PIDFILE"] if ENV["PIDFILE"]

# The jobs (Solid Queue, config/queue.yml) run inside the web server, so one
# container runs the whole server. On by default in production;
# SOLID_QUEUE_IN_PUMA=false leaves them to a process of their own (bin/jobs),
# and SOLID_QUEUE_IN_PUMA=true turns them on anywhere.
#
# Inside the web server they run as threads of its own process (async), not
# as four forked processes, each a copy of the app: a server's memory is one
# app's, and a 1 GB host holds two of them through a deploy. A job then shares
# the process with requests, so a long mirror sync can slow a page;
# SOLID_QUEUE_MODE=fork gives them processes of their own again.
solid_queue_in_puma = ENV.fetch("SOLID_QUEUE_IN_PUMA") { (ENV["RAILS_ENV"] == "production") ? "true" : "false" }
if %w[1 true yes].include?(solid_queue_in_puma.to_s.strip.downcase)
  plugin :solid_queue
  solid_queue_mode ENV.fetch("SOLID_QUEUE_MODE", "async")
end
