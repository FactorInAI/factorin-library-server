# The server's first login and its first library, made together from the
# first-run page (FirstRunsController) while the server has no login. The
# login is the server's admin (User) and the library's.
class FirstRun
  include ActiveModel::Model
  include ActiveModel::Attributes

  attribute :name, :string
  attribute :email, :string
  attribute :password, :string
  attribute :password_confirmation, :string
  attribute :library_name, :string

  validates :library_name, presence: true

  attr_reader :user, :library

  # The login, or nil with errors. Two first runs at once make one: the
  # table is locked while the second asks whether a login exists.
  def save
    @user = User.new(name: name, email: email, password: password, password_confirmation: password_confirmation)
    return unless [valid?, user.valid?].all?

    ActiveRecord::Base.transaction do
      User.connection.execute("LOCK TABLE users IN SHARE ROW EXCLUSIVE MODE")
      raise ActiveRecord::Rollback if User.exists?

      user.save!
      @library = Library.create!(name: library_name, creator: user)
    end
    user if library
  ensure
    user&.errors&.each { |error| errors.add(error.attribute, error.message) }
  end
end
