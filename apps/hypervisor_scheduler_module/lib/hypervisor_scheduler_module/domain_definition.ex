defmodule HypervisorSchedulerModule.DomainDefinition do
  @moduledoc "Builds the minimal, HSM-owned libvirt XML definition for a managed VM."

  alias LibvirtexCore.Error

  @identity_namespace "https://libvirtex.dev/xmlns/domain/1"

  @spec build(String.t(), pos_integer(), map()) :: {:ok, String.t()} | {:error, Error.t()}
  def build(vm_id, generation, spec)
      when is_binary(vm_id) and is_integer(generation) and generation > 0 do
    with :ok <- required_strings(spec, [:uuid, :disk_path, :bridge, :mac_address]),
         :ok <- positive(spec[:ram_bytes], :ram_bytes),
         :ok <- positive(spec[:vcpus], :vcpus) do
      {:ok, render(vm_id, generation, spec)}
    end
  end

  def build(_, _, _),
    do: {:error, Error.new(:validation, "invalid VM identity or placement generation")}

  defp render(vm_id, generation, spec) do
    name = Map.get(spec, :name, vm_id)
    emulator = Map.get(spec, :emulator, "/usr/libexec/qemu-kvm")
    memory_kib = div(spec.ram_bytes + 1023, 1024)

    """
    <domain type='kvm'>
      <name>#{escape(name)}</name>
      <uuid>#{escape(spec.uuid)}</uuid>
      <metadata>
        <libvirtex:identity xmlns:libvirtex='#{@identity_namespace}' version='1'>
          <libvirtex:vm-request-id>#{escape(vm_id)}</libvirtex:vm-request-id>
          <libvirtex:placement-generation>#{generation}</libvirtex:placement-generation>
        </libvirtex:identity>
      </metadata>
      <memory unit='KiB'>#{memory_kib}</memory>
      <currentMemory unit='KiB'>#{memory_kib}</currentMemory>
      <vcpu placement='static'>#{spec.vcpus}</vcpu>
      <os><type arch='x86_64' machine='q35'>hvm</type><boot dev='hd'/></os>
      <features><acpi/><apic/></features>
      <cpu mode='host-model' check='partial'><model fallback='allow'/></cpu>
      <on_poweroff>destroy</on_poweroff><on_reboot>restart</on_reboot><on_crash>destroy</on_crash>
      <devices>
        <emulator>#{escape(emulator)}</emulator>
        <disk type='file' device='disk'>
          <driver name='qemu' type='qcow2' discard='unmap'/>
          <source file='#{escape(spec.disk_path)}'/><target dev='sda' bus='virtio'/>
        </disk>
        <interface type='bridge'>
          <mac address='#{escape(spec.mac_address)}'/><source bridge='#{escape(spec.bridge)}'/><model type='virtio'/>
        </interface>
        <serial type='pty'><target type='isa-serial' port='0'/></serial>
        <console type='pty'><target type='serial' port='0'/></console>
        <graphics type='vnc' autoport='yes' listen='127.0.0.1'/>
        <memballoon model='virtio'/>
      </devices>
    </domain>
    """
    |> String.trim()
  end

  defp required_strings(spec, fields) when is_map(spec) do
    Enum.find_value(fields, :ok, fn field ->
      if is_binary(spec[field]) and spec[field] != "",
        do: nil,
        else: {:error, Error.new(:validation, "domain_spec.#{field} must be configured")}
    end)
  end

  defp required_strings(_, _), do: {:error, Error.new(:validation, "domain_spec must be a map")}
  defp positive(value, _) when is_integer(value) and value > 0, do: :ok

  defp positive(_, field),
    do: {:error, Error.new(:validation, "domain_spec.#{field} must be positive")}

  defp escape(value) do
    value
    |> to_string()
    |> String.replace("&", "&amp;")
    |> String.replace("<", "&lt;")
    |> String.replace(">", "&gt;")
    |> String.replace("'", "&apos;")
    |> String.replace("\"", "&quot;")
  end
end
