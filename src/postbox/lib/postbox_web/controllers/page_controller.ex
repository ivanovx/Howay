defmodule PostboxWeb.PageController do
  use PostboxWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end
end
