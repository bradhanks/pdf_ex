defmodule PdfEx.SessionTest do
  use ExUnit.Case, async: false

  alias PdfEx.{Glyphs, Session}
  alias PdfEx.Op.UpdateText
  alias PdfEx.Support.PdfFixtures

  defp open_glyph_session do
    {:ok, doc} = PdfEx.open(PdfFixtures.glyph_page())
    {:ok, indexed} = Glyphs.index(doc)
    [g | _] = indexed.glyphs |> Map.values() |> List.flatten()
    {:ok, id} = Session.open(doc)
    {id, g.id}
  end

  test "opening an explicit :id already in use errors and does not clobber the live snapshot" do
    {:ok, doc1} = PdfEx.open(PdfFixtures.glyph_page())
    {:ok, :dup} = Session.open(doc1, id: :dup)
    {:ok, before} = Session.fetch(:dup)

    {:ok, doc2} = PdfEx.open(PdfFixtures.glyph_page())
    assert {:error, :already_open} = Session.open(doc2, id: :dup)

    {:ok, after_attempt} = Session.fetch(:dup)
    assert after_attempt == before
    Session.close(:dup)
  end

  test "open + fetch returns the seeded document (read bypasses the server)" do
    {id, _uid} = open_glyph_session()
    assert {:ok, %PdfEx.Document{}} = Session.fetch(id)
    Session.close(id)
  end

  test "apply_op updates the snapshot; fetch reflects it" do
    {id, uid} = open_glyph_session()
    {:ok, _op} = Session.apply_op(id, %UpdateText{uid: uid, text: "Z"})

    {:ok, doc} = Session.fetch(id)
    assert map_size(doc.dirty_objects) == 1
    Session.close(id)
  end

  test "fetch on an unknown doc -> {:error, :no_session}" do
    assert {:error, :no_session} = Session.fetch(make_ref())
  end

  test "telemetry fires on the write path" do
    {id, uid} = open_glyph_session()
    ref = make_ref()
    parent = self()

    :telemetry.attach(
      "t-#{inspect(ref)}",
      [:pdf_ex, :session, :apply, :stop],
      fn _event, _measure, _meta, _cfg -> send(parent, {:telemetry, ref}) end,
      nil
    )

    {:ok, _} = Session.apply_op(id, %UpdateText{uid: uid, text: "Q"})
    assert_receive {:telemetry, ^ref}, 1000

    :telemetry.detach("t-#{inspect(ref)}")
    Session.close(id)
  end

  test "crash recovery (fix J): snapshot survives a killed session; supervisor restarts it" do
    {id, uid} = open_glyph_session()
    {:ok, _} = Session.apply_op(id, %UpdateText{uid: uid, text: "World"})
    {:ok, before} = Session.fetch(id)

    old_pid = Session.whereis(id)
    assert is_pid(old_pid)

    ref = Process.monitor(old_pid)
    Process.exit(old_pid, :kill)
    assert_receive {:DOWN, ^ref, :process, ^old_pid, _}, 1000

    # The snapshot outlived the session (it's owned by CacheOwner).
    {:ok, after_crash} = Session.fetch(id)
    assert after_crash.dirty_objects == before.dirty_objects

    # DynamicSupervisor restarts a fresh session for the same id.
    new_pid = wait_for_restart(id, old_pid, 50)
    assert is_pid(new_pid) and new_pid != old_pid

    {:ok, _} = Session.apply_op(id, %UpdateText{uid: uid, text: "Again"})
    Session.close(id)
  end

  defp wait_for_restart(_id, _old, 0), do: nil

  defp wait_for_restart(id, old, n) do
    case Session.whereis(id) do
      pid when is_pid(pid) and pid != old ->
        pid

      _ ->
        Process.sleep(20)
        wait_for_restart(id, old, n - 1)
    end
  end
end
