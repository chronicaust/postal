# frozen_string_literal: true

namespace :postal do
  desc "Reconcile one operator-owned local mail inventory"
  task local_mail: :environment do
    abort "Local provisioning disabled" unless ENV["POSTAL_LOCAL_PROVISION"] == "true"
    path = "/etc/postal/local-mail.json"
    stat = File.lstat(path)
    abort "Invalid inventory ownership" unless stat.file? && stat.uid.zero? && (stat.mode & 0o022).zero?
    manifest = JSON.parse(File.read(path))
    puts JSON.generate(LocalMailInventory.new(manifest).reconcile)
  end
end
