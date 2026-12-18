# Making a library: a name, and the person who makes it is its first member
# and an admin (Library#creator). A signed-in person who reaches no library
# is sent here from "/" (HomeController).
class LibrariesController < FactorinLibrary::ApplicationController
  # GET /libraries/new
  def new
    @library = Library.new
  end

  # POST /libraries
  def create
    @library = Library.new(name: params.dig(:library, :name), creator: current_user)

    if @library.save
      remember_library!(@library)
      redirect_to library_root_path(@library.slug), notice: t(".created", library: @library.name)
    else
      render :new, status: :unprocessable_content
    end
  end
end
