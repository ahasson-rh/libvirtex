defmodule HypervisorSchedulerModule.VirshAdapter do
  @behaviour HypervisorSchedulerModule.Libvirt

  alias LibvirtexCore.Error

  def observe do
    with {:ok, names} <- names(run(["list", "--all", "--name"])) do
      names
      |> Enum.map(&inspect_domain/1)
      |> collect_domains()
    end
  end

  def ensure_vm(vm_id, generation, %{domain_xml: domain_xml}) do
    case run(["dominfo", vm_id]) do
      {_output, 0} ->
        with :ok <- verify_identity(vm_id, generation), do: start_if_stopped(vm_id)

      {_output, _status} ->
        define_and_start(vm_id, domain_xml)
    end
  end

  def ensure_vm(_, _, _), do: {:error, Error.new(:validation, "domain XML is required")}

  def delete_vm(vm_id, generation) do
    case run(["dominfo", vm_id]) do
      {_output, 0} ->
        with :ok <- verify_identity(vm_id, generation),
             :ok <- stop_if_running(vm_id),
             do: command(["undefine", vm_id])

      {_output, _status} ->
        :ok
    end
  end

  defp run(arguments) do
    case Application.get_env(:hypervisor_scheduler_module, :virsh_runner) do
      nil ->
        System.cmd("virsh", ["--connect", "qemu:///system" | arguments], stderr_to_stdout: true)

      runner ->
        runner.(arguments)
    end
  end

  defp names({output, 0}), do: {:ok, String.split(output, "\n", trim: true)}

  defp names({_output, status}), do: {:error, {:virsh_exit, status}}

  defp inspect_domain(domain) do
    with {xml, 0} <- run(["dumpxml", domain]),
         {state, 0} <- run(["domstate", domain]) do
      identity = identity(xml)

      {:ok,
       %{
         domain: domain,
         managed?: not is_nil(identity),
         vm_id: identity && elem(identity, 0),
         generation: identity && elem(identity, 1),
         state: String.trim(state),
         resources: resources(xml)
       }}
    else
      {_output, status} -> {:error, {:virsh_exit, status}}
    end
  end

  defp collect_domains(results) do
    Enum.reduce_while(results, {:ok, []}, fn
      {:ok, domain}, {:ok, domains} -> {:cont, {:ok, [domain | domains]}}
      {:error, reason}, _ -> {:halt, {:error, reason}}
    end)
    |> then(fn
      {:ok, domains} -> {:ok, Enum.reverse(domains)}
      error -> error
    end)
  end

  defp define_and_start(vm_id, domain_xml) do
    path =
      Path.join(System.tmp_dir!(), "libvirtex-domain-#{System.unique_integer([:positive])}.xml")

    try do
      File.write!(path, domain_xml)

      with :ok <- command(["define", path]),
           do: command(["start", vm_id])
    after
      File.rm(path)
    end
  end

  defp verify_identity(vm_id, generation) do
    case run(["dumpxml", vm_id]) do
      {xml, 0} ->
        case identity(xml) do
          {^vm_id, ^generation} -> :ok
          _ -> {:error, Error.new(:conflict, "libvirt domain identity does not match placement")}
        end

      {_output, status} ->
        {:error, Error.new(:provider, "virsh dumpxml failed with status #{status}")}
    end
  end

  defp start_if_stopped(vm_id) do
    case run(["domstate", vm_id]) do
      {state, 0} when is_binary(state) ->
        if String.trim(state) == "running", do: :ok, else: command(["start", vm_id])

      {_output, status} ->
        {:error, Error.new(:provider, "virsh domstate failed with status #{status}")}
    end
  end

  defp stop_if_running(vm_id) do
    case run(["domstate", vm_id]) do
      {state, 0} when is_binary(state) ->
        if String.trim(state) == "running", do: command(["destroy", vm_id]), else: :ok

      {_output, status} ->
        {:error, Error.new(:provider, "virsh domstate failed with status #{status}")}
    end
  end

  defp command(arguments) do
    case run(arguments) do
      {_output, 0} ->
        :ok

      {_output, status} ->
        {:error, Error.new(:provider, "virsh command failed with status #{status}")}
    end
  end

  defp identity(xml) do
    with [_, vm_id] <-
           Regex.run(~r/<libvirtex:vm-request-id>([^<]+)<\/libvirtex:vm-request-id>/, xml),
         [_, generation_string] <-
           Regex.run(
             ~r/<libvirtex:placement-generation>(\d+)<\/libvirtex:placement-generation>/,
             xml
           ),
         {generation, ""} <- Integer.parse(generation_string) do
      {vm_id, generation}
    else
      _ -> nil
    end
  end

  defp resources(xml) do
    %{
      ram_bytes: memory_kib(xml) * 1024,
      vcpus: Regex.run(~r/<vcpu[^>]*>\s*(\d+)\s*<\/vcpu>/, xml) |> capture_integer()
    }
  end

  defp memory_kib(xml) do
    case Regex.run(~r/<currentMemory(?: unit='([^']+)')?>\s*(\d+)\s*<\/currentMemory>/, xml) do
      [_, unit, value] -> unit_to_kib(value, unit)
      [_, value] -> unit_to_kib(value, "KiB")
      nil -> 0
    end
  end

  defp unit_to_kib(value, unit) do
    value = String.to_integer(value)

    case String.downcase(unit) do
      "b" -> div(value, 1024)
      "kib" -> value
      "kb" -> value
      "mib" -> value * 1024
      "mb" -> value * 1024
      "gib" -> value * 1_048_576
      "gb" -> value * 1_048_576
      _ -> 0
    end
  end

  defp capture_integer([_, value]), do: String.to_integer(value)
  defp capture_integer(_), do: 0
end
