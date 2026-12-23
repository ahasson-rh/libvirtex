defmodule CommandControlModule.ErrorJSON do
  def render(_template, _assigns), do: %{error: %{message: "internal server error"}}
end
