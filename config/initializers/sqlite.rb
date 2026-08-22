# SQLite is the only datastore, so it is worth tuning explicitly rather than
# trusting defaults (SPEC §11.4). Rails 8 already sets WAL and a busy timeout;
# these add the rest and are harmless if a future Rails sets them too.
ActiveSupport.on_load(:active_record_sqlite3adapter) do
  ActiveRecord::ConnectionAdapters::SQLite3Adapter.class_eval do
    def configure_connection
      super
      raw_execute("PRAGMA synchronous = NORMAL", "SCHEMA")
      raw_execute("PRAGMA mmap_size = 268435456", "SCHEMA")
      raw_execute("PRAGMA temp_store = MEMORY", "SCHEMA")
    rescue ActiveRecord::StatementInvalid
      nil
    end
  end
end
