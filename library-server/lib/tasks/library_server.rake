# Provisioning from the command line, beside the first-run page and the
# Access tokens page: an administrator makes logins, their libraries and their
# tokens. In a container, through `docker compose exec`:
#
#   docker compose exec web bin/rails "library_server:library[Notes,me@example.com]"
#   docker compose exec -it web bin/rails "library_server:password[me@example.com]"
#   docker compose exec web bin/rails "library_server:token[me@example.com]"
namespace :library_server do
  def library_server_user(email)
    abort "An email is required" if email.blank?
    # A login made here has a password nobody knows until one is set
    # (library_server:password) or reset from the sign-in page.
    User.find_or_create_by!(email: email.strip.downcase) { it.password = SecureRandom.base58(24) }
  end

  desc "Create a library, and its admin's login if it has none: library_server:library[name,email]"
  task :library, %i[name email] => :environment do |_task, args|
    abort "A name is required" if args[:name].blank?
    library = Library.create!(name: args[:name], creator: library_server_user(args[:email]))
    puts "Created #{library.name} (#{library.slug}), administered by #{args[:email]}"
  end

  # The password is read from standard input, not taken as an argument, so it
  # stays out of the shell's history and the process list. At a terminal it
  # is asked for without echo; otherwise the first line is the password.
  desc "Set a login's password for the sign-in page, read from standard input: library_server:password[email]"
  task :password, %i[email] => :environment do |_task, args|
    user = library_server_user(args[:email])
    line =
      if $stdin.tty?
        require "io/console"
        $stderr.print "Password for #{user.email}: "
        $stdin.noecho(&:gets).tap { $stderr.puts }
      else
        $stdin.gets
      end
    password = line.to_s.chomp
    abort "A password is required" if password.empty?

    user.update!(password: password)
    puts "Set the password for #{user.email}"
  end

  desc "Issue an access token for MCP, printed once: library_server:token[email,scopes,days]"
  task :token, %i[email scopes days] => :environment do |_task, args|
    scopes = args[:scopes].presence&.split(/[\s+]+/) || %w[content:read content:write]
    unknown = scopes - AccessToken.available_scopes
    abort "Not a scope here: #{unknown.join(", ")} (#{AccessToken.available_scopes.join(", ")})" if unknown.any?
    lifetime = args[:days].present? ? Integer(args[:days], exception: false)&.days : AccessToken::DEFAULT_LIFETIME
    abort "Days is a whole number" unless lifetime&.positive?

    token, secret = AccessToken.issue!(user: library_server_user(args[:email]), scopes: scopes, lifetime: lifetime)
    warn "Token #{token.id}, expires #{token.expires_at.to_date}"
    puts secret
  end

  desc "List a login's access tokens, live and ended: library_server:tokens[email]"
  task :tokens, %i[email] => :environment do |_task, args|
    user = User.find_by(email: args[:email].to_s.strip.downcase) or abort "No login #{args[:email]}"
    AccessToken.where(user: user).order(:created_at).each do |token|
      state = if token.revoked_at then "revoked #{token.revoked_at.to_date}"
      elsif token.live? then "live"
      else "expired"
      end
      puts [token.id, token.scopes.join("+"), "issued #{token.created_at.to_date}",
        "expires #{token.expires_at&.to_date || "never"}", state].join("  ")
    end
  end

  desc "Revoke an access token by its id (library_server:tokens lists them): library_server:revoke[id]"
  task :revoke, %i[id] => :environment do |_task, args|
    token = AccessToken.find_by(id: args[:id]) or abort "No token #{args[:id]}"
    token.revoke!
    puts "Revoked #{token.id} (#{token.user.email})"
  end
end
