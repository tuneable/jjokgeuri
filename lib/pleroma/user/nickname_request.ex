# Akkoma: Magically expressive social media
# Copyright © 2026 Akkoma Authors <https://akkoma.dev/>
# SPDX-License-Identifier: AGPL-3.0-only

defmodule Pleroma.User.NicknameRequest do
  use Ecto.Schema

  import Ecto.Changeset
  import Ecto.Query

  alias Pleroma.Repo
  alias Pleroma.User

  schema "nickname_requests" do
    belongs_to(:user, User, type: FlakeId.Ecto.CompatType)
    field(:nickname, :string)
    field(:state, Pleroma.User.NicknameRequest.State)
    field(:user_comment, :string)
    field(:mod_comment, :string)

    timestamps(updated_at: false, type: :utc_datetime)
    field(:processed_at, :utc_datetime)
  end

  defp validate_constraints(changeset) do
    changeset
    |> unique_constraint(:nickname, name: :nickname_requests_casefolded_nickname_index)
    |> unique_constraint(:user_id, name: :nickname_requests_unique_pending)
  end

  defp new_entry_cs(params, allow_priv_params) do
    priv_params = if allow_priv_params, do: [:mod_comment, :processed_at], else: []

    %__MODULE__{}
    |> cast(params, [:user_id, :nickname, :state, :user_comment | priv_params])
    |> validate_required([:user_id, :nickname, :state])
    |> validate_constraints()
  end

  defp new_entry(user, params, allow_priv_params \\ false)

  defp new_entry(%User{local: true, id: id}, params, allow_priv_params) do
    new_entry_cs([{:user_id, id} | params], allow_priv_params)
    |> Repo.insert()
  end

  defp new_entry(%User{}, _, _) do
    raise "Only local users are tracked in nickname requests table!"
  end

  defp mod_decision_cs(%__MODULE__{} = request, new_state, comment) do
    processed_at = DateTime.utc_now()

    request
    |> cast([state: new_state, mod_comment: comment, processed_at: processed_at], [:state])
    |> validate_constraints()
  end

  defp mod_decision(%__MODULE__{} = request, new_state, comment) do
    mod_decision_cs(request, new_state, comment)
    |> Repo.update()
  end

  defp get_query(user_id, nickname, state) do
    %__MODULE__{}
    |> where(
      [rq],
      rq.user_id == ^user_id and rq.state == ^state and
        fragment("LOWER(?) = LOWER(?)", rq.nickname, ^nickname)
    )
  end

  defp get(user_id, nickname, state) do
    get_query(user_id, nickname, state)
    |> Repo.one()
  end

  def add_new_user(%User{} = user) do
    new_entry(
      user,
      [
        nickname: user.nickname,
        state: :approved,
        processed_at: user.inserted_at,
        mod_comment: "registration"
      ],
      true
    )
  end

  def add_pending_nick(%User{} = user, new_nick, comment) do
    new_entry(user, nickname: new_nick, user_comment: comment, state: :pending)
  end

  def add_forced_nick(%User{} = user, new_nick, mod_comment) do
    new_entry(user, [nickname: new_nick, mod_comment: mod_comment, state: :approved], true)
  end

  def withdraw_pending_nick(user_id, pending_nick) do
    {del_cnt, _} =
      get_query(user_id, :pending, pending_nick)
      |> Repo.delete_all()

    # all other counts ought to be impossible due to unique constraints
    cond do
      del_cnt == 1 -> :ok
      del_cnt == 0 -> {:error, :not_found}
    end
  end

  def decide_pending_nick(user_id, pending_nick, fate, mod_comment)
      when fate in [:approved, :rejected] do
    with %__MODULE__{} = rq <- get(user_id, :pending, pending_nick) do
      mod_decision(rq, fate, mod_comment)
    else
      nil -> {:error, :not_found}
    end
  end

  def count_used_nicks(user_id) do
    %__MODULE__{}
    |> where([rq], rq.user_id == ^user_id and rq.state == :approved)
    |> Repo.aggregate(:count)
  end

  def has_pending_request(user_id) do
    %__MODULE__{}
    |> where([rq], rq.user_id == ^user_id and rq.state == :pending)
    |> Repo.exists?()
  end

  def get_history(user_id) do
    %__MODULE__{}
    |> where([rq], rq.user_id == ^user_id)
    |> order_by([rq], rq.inserted_at)
    |> Repo.all()
  end
end
