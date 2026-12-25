defmodule TexttileWeb.CommentsLiveTest do
  use TexttileWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Texttile.ArticlesFixtures

  alias Texttile.Comments
  alias Texttile.Settings

  setup :register_and_log_in_user

  defp post!(article, attrs \\ %{}) do
    attrs =
      Map.merge(
        %{
          "name" => "Grandma Christel",
          "email" => "christel@example.org",
          "body" => "More of the dog, please."
        },
        attrs
      )

    {:ok, comment} = Comments.post(article, attrs, confirm_url: &"http://test/#{&1}")
    comment
  end

  test "Reply answers the writer by mail, and the website stands after the moment", %{
    conn: conn
  } do
    article = published_post(title: "Harbor mornings")
    comment = post!(article, %{"website" => "https://christel.example.org/garden"})

    {:ok, view, _html} = live(conn, ~p"/admin/comments")

    assert has_element?(view, "#comment-#{comment.id}", "Grandma Christel")

    assert has_element?(
             view,
             ~s(#comment-#{comment.id} .cmt-acts a[href="mailto:christel@example.org"][title="Write to christel@example.org"])
           )

    assert has_element?(
             view,
             ~s(#comment-#{comment.id} .cmt-sub a.cmt-web[href="https://christel.example.org/garden"][rel~="nofollow"])
           )
  end

  test "an empty overview says every comment will show up here", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/admin/comments")

    assert has_element?(view, "h1.page-h", "Comments")
    assert has_element?(view, "#commentsList", "No comments yet, anywhere")
    assert has_element?(view, "#commentsRule", "Readers confirm their own comments by email")
  end

  test "lists the latest comments across texts with their marks and jumps", %{conn: conn} do
    a = published_post(title: "Harbor mornings")
    b = published_post(title: "Doors of Vilnius")
    waiting = post!(a)
    confirmed = post!(b, %{"email" => "jens@example.org", "body" => "Good set."})
    {:ok, _} = Comments.confirm(confirmed.address.token)

    {:ok, view, _html} = live(conn, ~p"/admin/comments")

    assert has_element?(view, "#comment-#{waiting.id}", "Unconfirmed")
    assert has_element?(view, "#comment-#{confirmed.id}", "Good set.")
    refute has_element?(view, "#comment-#{confirmed.id} .wait")

    # the entry stands alone under the name, as the jump to its tab
    assert has_element?(
             view,
             ~s(#comment-#{waiting.id} a.cmt-ent[href="/admin/texts/#{a.id}?tab=comments"]),
             "Harbor mornings"
           )
  end

  # the comments that wait for a decision are counted where every
  # admin screen points at Comments: the desk's row of sections and a
  # phone's bar
  test "every admin screen counts the comments that wait", %{conn: conn} do
    article = published_post()
    post!(article)
    post!(article, %{"email" => "jens@example.org", "body" => "Good set."})

    {:ok, view, _html} = live(conn, ~p"/admin/tags")

    assert has_element?(view, "#navWaiting", "2")
    assert has_element?(view, "#barWaiting", "2")
  end

  # with confirmation off a reader's comment stands at once: nothing
  # waits, and Comments has no Approve to clear a count with
  test "no count stands while readers need not confirm", %{conn: conn} do
    {:ok, _} = Settings.put(:comments_require_confirmation, false)
    post!(published_post())

    {:ok, view, _html} = live(conn, ~p"/admin/tags")

    refute has_element?(view, "#navWaiting")
    refute has_element?(view, "#barWaiting")
  end

  test "no count stands while nothing waits", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/admin/tags")

    refute has_element?(view, "#navWaiting")
    refute has_element?(view, "#barWaiting")
  end

  describe "the status filter" do
    test "narrows the list, and each status says how many it holds", %{conn: conn} do
      article = published_post()
      waiting = post!(article)
      confirmed = post!(article, %{"email" => "jens@example.org", "body" => "Good set."})
      {:ok, _} = Comments.confirm(confirmed.address.token)

      {:ok, view, _html} = live(conn, ~p"/admin/comments")

      assert has_element?(view, ~s(#commentFilter a[data-f="all"].on), "2")
      assert has_element?(view, ~s(#commentFilter a[data-f="waiting"]), "1")
      assert has_element?(view, ~s(#commentFilter a[data-f="confirmed"]), "1")

      view |> element(~s(#commentFilter a[data-f="waiting"])) |> render_click()

      assert_patch(view, ~p"/admin/comments?status=waiting")
      assert has_element?(view, ~s(#commentFilter a[data-f="waiting"].on))
      assert has_element?(view, "#comment-#{waiting.id}")
      refute has_element?(view, "#comment-#{confirmed.id}")
    end

    test "a released comment leaves the waiting filter and finds its own", %{conn: conn} do
      comment = post!(published_post())

      {:ok, view, _html} = live(conn, ~p"/admin/comments?status=waiting")
      view |> element("#comment-#{comment.id} button", "Approve") |> render_click()

      refute has_element?(view, "#comment-#{comment.id}")
      assert has_element?(view, "#commentsList", "No comments here.")

      {:ok, view, _html} = live(conn, ~p"/admin/comments?status=released")
      assert has_element?(view, "#comment-#{comment.id}")
      refute has_element?(view, "#comment-#{comment.id} .wait")
    end

    test "the statuses of the confirmation go with the setting", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/admin/comments?status=waiting")

      {:ok, _} = Settings.put(:comments_require_confirmation, false)

      refute has_element?(view, ~s(#commentFilter a[data-f="waiting"]))
      refute has_element?(view, ~s(#commentFilter a[data-f="confirmed"]))
      assert has_element?(view, ~s(#commentFilter a[data-f="all"].on))
    end

    test "an address that means nothing is the first page of everything", %{conn: conn} do
      comment = post!(published_post())

      {:ok, view, _html} = live(conn, ~p"/admin/comments?status=nonsense&page=nonsense")

      assert has_element?(view, ~s(#commentFilter a[data-f="all"].on))
      assert has_element?(view, "#comment-#{comment.id}")
    end
  end

  describe "many comments at once" do
    defp wave(count), do: Texttile.CommentsFixtures.wave!(published_post(), count)

    defp start_selecting(view) do
      view |> element("#toggleSelect") |> render_click()
    end

    defp tick(view, comment) do
      view |> element("#comment-#{comment.id} input[type=checkbox]") |> render_click()
    end

    test "Approve all takes every comment of the filter, across the pages", %{conn: conn} do
      comments = wave(26)

      {:ok, view, _html} = live(conn, ~p"/admin/comments?status=waiting")
      start_selecting(view)

      assert has_element?(view, "#commentTools", "Select all")
      view |> element("#bulk-release", "Approve all 26") |> render_click()
      assert has_element?(view, "#dialog", "Approve 26 comments?")
      assert has_element?(view, "#dialog", "no way back except Delete")
      assert Comments.status_counts()["waiting"] == 26

      view |> element("#dialog-ok") |> render_click()

      refute has_element?(view, "#dialog")
      assert Comments.status_counts()["waiting"] == 0
      assert Comments.status_counts()["released"] == 26
      assert has_element?(view, "#commentsList", "No comments here.")
      assert Enum.all?(comments, &Comments.released?(Comments.get_comment!(&1.id)))
    end

    test "the row boxes narrow the action to what they name", %{conn: conn} do
      [one, two, three] = wave(3)

      {:ok, view, _html} = live(conn, ~p"/admin/comments?status=waiting")
      start_selecting(view)

      tick(view, one)
      tick(view, two)
      tick(view, three)
      tick(view, three)

      assert has_element?(view, "#commentTools", "2 selected")
      assert has_element?(view, "#comment-#{one.id}.on input[checked]")
      refute has_element?(view, "#comment-#{three.id}.on")

      view |> element("#bulk-delete", "Delete 2") |> render_click()
      assert has_element?(view, "#dialog", "Delete 2 comments?")
      view |> element("#dialog-ok") |> render_click()

      assert Comments.ids("waiting") == [three.id]
      refute has_element?(view, "#commentTools")
      start_selecting(view)
      assert has_element?(view, "#commentTools", "Select all")
      assert has_element?(view, "#bulk-delete", "Delete all 1")
    end

    test "Select all ticks the whole filter and takes it back", %{conn: conn} do
      wave(26)

      {:ok, view, _html} = live(conn, ~p"/admin/comments?status=waiting")
      start_selecting(view)

      view |> element("#selectAll") |> render_click()
      assert has_element?(view, "#commentTools", "26 selected")
      assert has_element?(view, "#selectAll[checked]")
      assert has_element?(view, "#bulk-delete", "Delete 26")

      view |> element("#selectAll") |> render_click()
      assert has_element?(view, "#commentTools", "Select all")
      refute has_element?(view, "#selectAll[checked]")
    end

    test "the selection stays over the pages and goes with the filter", %{conn: conn} do
      comments = wave(26)

      {:ok, view, _html} = live(conn, ~p"/admin/comments?status=waiting")
      start_selecting(view)

      tick(view, List.last(comments))
      view |> element("#next-page") |> render_click()
      assert has_element?(view, "#commentTools", "1 selected")

      view |> element(~s(#commentFilter a[data-f="all"])) |> render_click()
      refute has_element?(view, "#commentTools")
    end

    test "the dialog acts on what it named, not on what came after it", %{conn: conn} do
      [only] = wave(1)
      article = Texttile.Articles.get_article!(only.article_id)

      {:ok, view, _html} = live(conn, ~p"/admin/comments?status=waiting")
      start_selecting(view)
      view |> element("#bulk-release") |> render_click()

      late = post!(article, %{"email" => "late@example.org"})
      view |> element("#dialog-ok") |> render_click()

      assert Comments.ids("waiting") == [late.id]
    end

    test "a comment another admin took leaves the selection", %{conn: conn} do
      [one, two] = wave(2)

      {:ok, view, _html} = live(conn, ~p"/admin/comments?status=waiting")
      start_selecting(view)
      tick(view, one)
      tick(view, two)

      {:ok, _} = Comments.delete_comment(two)

      assert has_element?(view, "#commentTools", "1 selected")
    end

    test "each filter offers what its comments can do", %{conn: conn} do
      [waiting, confirmed, released] = wave(3)
      {:ok, _} = Comments.confirm(confirmed.address.token)
      {:ok, _} = Comments.release_comment(released.id)

      {:ok, view, _html} = live(conn, ~p"/admin/comments")
      start_selecting(view)
      refute has_element?(view, "#bulk-release")
      assert has_element?(view, "#bulk-delete", "Delete all 3")

      {:ok, view, _html} = live(conn, ~p"/admin/comments?status=confirmed")
      start_selecting(view)
      refute has_element?(view, "#bulk-release")
      assert has_element?(view, "#bulk-delete", "Delete all 1")

      {:ok, _} = Comments.delete_comment(waiting)
      {:ok, view, _html} = live(conn, ~p"/admin/comments?status=trash")
      start_selecting(view)
      refute has_element?(view, "#bulk-delete")
      assert has_element?(view, "#bulk-restore", "Restore all 1")
    end

    test "an empty filter has nothing to act on", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/admin/comments")
      refute has_element?(view, "#commentTools")
    end

    test "Restore brings a whole wave back out of the trash", %{conn: conn} do
      comments = wave(3)
      Comments.delete_comments(Enum.map(comments, & &1.id))

      {:ok, view, _html} = live(conn, ~p"/admin/comments?status=trash")
      start_selecting(view)

      view |> element("#trash-#{hd(comments).id} input[type=checkbox]") |> render_click()
      view |> element("#bulk-restore", "Restore 1") |> render_click()
      view |> element("#dialog-ok") |> render_click()

      assert Comments.status_counts()["trash"] == 2
      assert Comments.ids("waiting") == [hd(comments).id]
    end

    test "a cancelled question changes nothing", %{conn: conn} do
      wave(2)

      {:ok, view, _html} = live(conn, ~p"/admin/comments?status=waiting")
      start_selecting(view)
      view |> element("#bulk-delete") |> render_click()
      view |> element("#dialog-cancel") |> render_click()

      refute has_element?(view, "#dialog")
      assert Comments.status_counts()["waiting"] == 2
    end

    test "the other admin's screen follows", %{conn: conn} do
      [comment] = wave(1)

      {:ok, view, _html} = live(conn, ~p"/admin/comments?status=waiting")
      {:ok, other, _html} = live(conn, ~p"/admin/comments?status=waiting")

      start_selecting(view)
      view |> element("#bulk-delete") |> render_click()
      view |> element("#dialog-ok") |> render_click()

      refute has_element?(other, "#comment-#{comment.id}")
    end
  end

  describe "the pager" do
    setup do
      %{comments: Texttile.CommentsFixtures.wave!(published_post(), 26)}
    end

    test "walks every comment of the status", %{conn: conn, comments: comments} do
      {:ok, view, _html} = live(conn, ~p"/admin/comments?status=waiting")

      assert has_element?(view, "#comment-#{List.last(comments).id}")
      refute has_element?(view, "#comment-#{hd(comments).id}")
      assert has_element?(view, "#pager", "Page 1 of 2")
      refute has_element?(view, "#prev-page")

      view |> element("#next-page") |> render_click()

      assert_patch(view, ~p"/admin/comments?page=2&status=waiting")
      assert has_element?(view, "#comment-#{hd(comments).id}")
      refute has_element?(view, "#comment-#{List.last(comments).id}")
      refute has_element?(view, "#next-page")
    end

    test "changing the status starts on its first page", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/admin/comments?page=2")

      view |> element(~s(#commentFilter a[data-f="waiting"])) |> render_click()

      assert_patch(view, ~p"/admin/comments?status=waiting")
      assert has_element?(view, "#pager", "Page 1 of 2")
    end

    test "deleting the last row of the last page lands on the page before", %{
      conn: conn,
      comments: comments
    } do
      {:ok, view, _html} = live(conn, ~p"/admin/comments?page=2")

      view |> element("#comment-#{hd(comments).id} button", "Delete") |> render_click()
      view |> element("#dialog-ok") |> render_click()

      assert has_element?(view, "#comment-#{Enum.at(comments, 1).id}")
      refute has_element?(view, "#pager")
    end
  end

  test "delete asks first, and the words stay while the question stands", %{conn: conn} do
    article = published_post()
    comment = post!(article)

    {:ok, view, _html} = live(conn, ~p"/admin/comments")

    view |> element("#comment-#{comment.id} button", "Delete") |> render_click()

    assert has_element?(view, "#dialog", "Delete the comment of Grandma Christel?")
    assert has_element?(view, "#dialog", "keeps it for 30 days")
    assert has_element?(view, "#comment-#{comment.id}")
    assert Comments.status_counts()["all"] == 1

    view |> element("#dialog-cancel") |> render_click()

    refute has_element?(view, "#dialog")
    assert Comments.status_counts()["all"] == 1
  end

  test "delete removes the comment silently, live for everybody", %{conn: conn} do
    article = published_post()
    comment = post!(article)

    {:ok, view, _html} = live(conn, ~p"/admin/comments")
    {:ok, other, _html} = live(conn, ~p"/admin/comments")

    view |> element("#comment-#{comment.id} button", "Delete") |> render_click()
    view |> element("#dialog-ok") |> render_click()

    refute has_element?(view, "#dialog")
    refute has_element?(view, "#comment-#{comment.id}")
    refute has_element?(other, "#comment-#{comment.id}")
    assert Comments.for_article(article.id) == []
  end

  test "two admins deleting the same comment is no crash", %{conn: conn} do
    article = published_post()
    comment = post!(article)

    {:ok, one, _html} = live(conn, ~p"/admin/comments")
    {:ok, two, _html} = live(conn, ~p"/admin/comments")

    one |> element("#comment-#{comment.id} button", "Delete") |> render_click()
    one |> element("#dialog-ok") |> render_click()

    render_click(two, "delete_comment", %{"id" => comment.id})
    render_click(two, "confirm_delete_comment", %{"id" => comment.id})

    refute has_element?(two, "#comment-#{comment.id}")
    assert Comments.status_counts()["all"] == 0
  end

  test "the words keep the line breaks the reader typed", %{conn: conn} do
    article = published_post()
    comment = post!(article, %{"body" => "One line.\n\nAnd another one."})

    {:ok, view, _html} = live(conn, ~p"/admin/comments")

    html = view |> element("#comment-#{comment.id} p.comment-body") |> render()
    assert html =~ "One line.\n\nAnd another one."
    refute html =~ ">\n  One line"
  end

  test "a fresh comment arrives without a reload", %{conn: conn} do
    article = published_post()
    {:ok, view, _html} = live(conn, ~p"/admin/comments")

    comment = post!(article)
    assert has_element?(view, "#comment-#{comment.id}")
  end

  describe "the trash" do
    test "delete puts the comment in the trash, restore brings it back", %{conn: conn} do
      article = published_post(title: "Harbor mornings")
      comment = post!(article)

      {:ok, view, _html} = live(conn, ~p"/admin/comments")

      view |> element("#comment-#{comment.id} button", "Delete") |> render_click()
      view |> element("#dialog-ok") |> render_click()

      refute has_element?(view, "#comment-#{comment.id}")
      assert has_element?(view, ~s(#commentFilter a[data-f="trash"]), "1")

      view |> element(~s(#commentFilter a[data-f="trash"])) |> render_click()

      assert has_element?(view, "#trash-#{comment.id}", "More of the dog")
      assert has_element?(view, "#trash-#{comment.id}", "Harbor mornings")
      assert has_element?(view, "#trash-#{comment.id}", "goes for good")

      view |> element("#trash-#{comment.id} button", "Restore") |> render_click()

      refute has_element?(view, "#trash-#{comment.id}")
      assert has_element?(view, "#commentsList", "No comments here.")
      assert Enum.map(Comments.for_article(article.id), & &1.id) == [comment.id]
    end

    test "the trash of one screen shows on the other", %{conn: conn} do
      article = published_post()
      comment = post!(article)

      {:ok, view, _html} = live(conn, ~p"/admin/comments")
      {:ok, other, _html} = live(conn, ~p"/admin/comments?status=trash")

      view |> element("#comment-#{comment.id} button", "Delete") |> render_click()
      view |> element("#dialog-ok") |> render_click()
      assert has_element?(other, "#trash-#{comment.id}")

      other |> element("#trash-#{comment.id} button", "Restore") |> render_click()
      refute has_element?(other, "#trash-#{comment.id}")
      assert has_element?(view, "#comment-#{comment.id}")
    end

    test "the trash shows every deleted comment, page by page", %{conn: conn} do
      article = published_post()

      comments =
        for comment <- Texttile.CommentsFixtures.wave!(article, 26) do
          {:ok, _} = Comments.delete_comment(comment)
          comment
        end

      {:ok, view, _html} = live(conn, ~p"/admin/comments?status=trash")

      assert has_element?(view, "#commentsList", "26 deleted comments wait here")
      assert has_element?(view, "#trash-#{List.last(comments).id}")
      refute has_element?(view, "#trash-#{hd(comments).id}")

      view |> element("#next-page") |> render_click()
      assert has_element?(view, "#trash-#{hd(comments).id}")
    end

    test "a comment another admin restored first is no crash", %{conn: conn} do
      article = published_post()
      comment = post!(article)
      {:ok, _} = Comments.delete_comment(comment)

      {:ok, view, _html} = live(conn, ~p"/admin/comments")
      {:ok, _} = Comments.restore_comment(comment.id)

      render_click(view, "restore_comment", %{"id" => comment.id})
      refute has_element?(view, "#trash-#{comment.id}")
    end
  end

  describe "edit" do
    test "changes the words in place and marks the comment", %{conn: conn} do
      article = published_post()
      comment = post!(article)

      {:ok, view, _html} = live(conn, ~p"/admin/comments")
      {:ok, other, _html} = live(conn, ~p"/admin/comments")

      view |> element("#comment-#{comment.id} button", "Edit") |> render_click()

      view
      |> form("#edit-comment-#{comment.id}", %{"body" => "Less of the dog, please."})
      |> render_submit()

      assert has_element?(view, "#comment-#{comment.id}", "Less of the dog, please.")
      assert has_element?(view, "#comment-#{comment.id}", "edited")
      refute has_element?(view, "#edit-comment-#{comment.id}")
      assert has_element?(other, "#comment-#{comment.id}", "Less of the dog, please.")
    end

    test "cancel leaves the words as they were", %{conn: conn} do
      article = published_post()
      comment = post!(article)

      {:ok, view, _html} = live(conn, ~p"/admin/comments")
      view |> element("#comment-#{comment.id} button", "Edit") |> render_click()
      view |> element("#edit-comment-#{comment.id} button", "Cancel") |> render_click()

      refute has_element?(view, "#edit-comment-#{comment.id}")
      assert has_element?(view, "#comment-#{comment.id}", "More of the dog, please.")
      refute has_element?(view, "#comment-#{comment.id}", "edited")
    end

    test "empty words keep the form open and say so", %{conn: conn} do
      article = published_post()
      comment = post!(article)

      {:ok, view, _html} = live(conn, ~p"/admin/comments")
      view |> element("#comment-#{comment.id} button", "Edit") |> render_click()

      view |> form("#edit-comment-#{comment.id}", %{"body" => "   "}) |> render_submit()

      assert has_element?(view, "#edit-comment-#{comment.id}", "A comment needs some words")
      assert Comments.get_comment!(comment.id).body == "More of the dog, please."
    end

    test "words beyond the limit say so, and not that there are none", %{conn: conn} do
      article = published_post()
      comment = post!(article)

      {:ok, view, _html} = live(conn, ~p"/admin/comments")
      view |> element("#comment-#{comment.id} button", "Edit") |> render_click()

      view
      |> form("#edit-comment-#{comment.id}", %{"body" => String.duplicate("b", 4001)})
      |> render_submit()

      assert has_element?(view, "#edit-comment-#{comment.id}", "4000 characters at most")
      refute has_element?(view, "#edit-comment-#{comment.id}", "needs some words")
      assert Comments.get_comment!(comment.id).body == "More of the dog, please."
    end

    test "only one comment is open at a time", %{conn: conn} do
      article = published_post()
      one = post!(article)
      two = post!(article, %{"email" => "jens@example.org", "body" => "Good set."})

      {:ok, view, _html} = live(conn, ~p"/admin/comments")
      view |> element("#comment-#{one.id} button", "Edit") |> render_click()
      view |> element("#comment-#{two.id} button", "Edit") |> render_click()

      refute has_element?(view, "#edit-comment-#{one.id}")
      assert has_element?(view, "#edit-comment-#{two.id}")
    end
  end

  describe "release" do
    test "lets one comment through and leaves the address waiting", %{conn: conn} do
      article = published_post()
      comment = post!(article)

      {:ok, view, _html} = live(conn, ~p"/admin/comments")
      assert has_element?(view, "#comment-#{comment.id}", "Unconfirmed")

      view |> element("#comment-#{comment.id} button", "Approve") |> render_click()

      refute has_element?(view, "#comment-#{comment.id} .wait")
      refute has_element?(view, "#comment-#{comment.id} button", "Approve")
      # an empty filter leaves the row, and the released one joins it
      refute has_element?(view, ~s(#commentFilter a[data-f="waiting"]))
      assert has_element?(view, ~s(#commentFilter a[data-f="released"]), "1")
      assert Comments.shown_to_readers?(Comments.get_comment!(comment.id))

      # the next comment from the same address waits like every other
      later = post!(article, %{"body" => "And another thing"})
      assert has_element?(view, "#comment-#{later.id}", "Unconfirmed")
    end

    test "a confirmed comment is never offered a release", %{conn: conn} do
      article = published_post()
      comment = post!(article)
      {:ok, _} = Comments.confirm(comment.address.token)

      {:ok, view, _html} = live(conn, ~p"/admin/comments")
      refute has_element?(view, "#comment-#{comment.id} button", "Approve")
    end

    test "with the setting off nothing waits and nothing is released", %{conn: conn} do
      {:ok, _} = Settings.put(:comments_require_confirmation, false)
      article = published_post()
      comment = post!(article)

      {:ok, view, _html} = live(conn, ~p"/admin/comments")
      refute has_element?(view, "#comment-#{comment.id} button", "Approve")
      # an empty Released filter has nothing left to fill it
      refute has_element?(view, "#commentFilter [data-f=released]")
    end
  end

  test "the rule follows the setting as it changes", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/admin/comments")
    assert has_element?(view, "#commentsRule", "Readers confirm their own comments by email")
    assert has_element?(view, "#commentsRule", "expire after 3 days")

    {:ok, _} = Settings.put(:comments_require_confirmation, false)
    assert has_element?(view, "#commentsRule", "Comments appear the moment a reader sends them")
  end
end
