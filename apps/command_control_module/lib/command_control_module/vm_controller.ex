defmodule CommandControlModule.VMController do
  use Phoenix.Controller, formats: [:json]
  alias CommandControlModule.API

  def create(conn, params) do
    case API.create_vm(params, actor(conn)) do
      {:ok, request} -> conn |> put_status(:created) |> json(request_json(request))
      {:error, error} -> conn |> put_status(:unprocessable_entity) |> json(error_json(error))
    end
  end

  def show(conn, %{"id" => id}) do
    case API.get_vm(id) do
      {:ok, request} -> json(conn, request_json(request))
      :not_found -> conn |> put_status(:not_found) |> json(%{error: %{message: "not found"}})
    end
  end

  def delete(conn, %{"id" => id} = params) do
    case API.delete_vm(id, Map.get(params, "idempotency_key", "delete:" <> id), actor(conn)) do
      {:ok, request} -> json(conn, request_json(request))
      {:error, error} -> conn |> put_status(:unprocessable_entity) |> json(error_json(error))
    end
  end

  defp actor(conn), do: List.first(Plug.Conn.get_req_header(conn, "x-libvirtex-actor")) || "api"

  defp request_json(request),
    do: %{
      id: request.id,
      desired_state: request.desired_state,
      lifecycle_state: request.lifecycle_state
    }

  defp error_json(%{message: message}), do: %{error: %{message: message}}
end
