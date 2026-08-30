class AddTokenToRevealLinks < ActiveRecord::Migration[8.1]
  def change
    # The plaintext beside its digest, encrypted, exactly as `shares.token` is
    # and for the same reason: the panel prints an invite's URL every time it is
    # opened, and that is a GET (SPEC §3.16, §8.10). A digest cannot be turned
    # back into a link.
    #
    # It costs nothing that was not already spent: a database read with the keys
    # already yields `shares.token`, which is a permanent address rather than a
    # link that expires in a week and dies the moment it is opened.
    add_column :reveal_links, :token, :text
  end
end
