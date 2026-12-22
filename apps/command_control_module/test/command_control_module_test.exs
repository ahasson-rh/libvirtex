defmodule CommandControlModuleTest do
  use ExUnit.Case
  doctest CommandControlModule

  test "greets the world" do
    assert CommandControlModule.hello() == :world
  end
end
