require "../spec_helper"
require "../../src/runtime/scheduler"

private def build
  repository = Fakes::SteamVRRepository.new
  steamvr = SteamVR::Usecase.new(repository, Fakes::ManifestStore.new, "C:/data/app.vrmanifest", "C:/Tools/KxSleepKeeper.exe")
  {Runtime::Scheduler.new(steamvr, Error::Usecase.new), repository}
end

describe Runtime::Scheduler do
  describe "#step" do
    it "SteamVR の終了イベントを受けたら終了を求める" do
      scheduler, repository = build
      scheduler.step
      scheduler.quit_requested?.should be_false

      repository.quit = true
      scheduler.step(Time.instant + Runtime::Scheduler::QUIT_POLL_INTERVAL)

      scheduler.quit_requested?.should be_true
    end

    # 主ループは 10 ミリ秒ごとに回る。毎回イベントを読みにいかない。
    it "確認の間隔が空くまでは終了イベントを読まない" do
      scheduler, repository = build
      now = Time.instant
      scheduler.step(now)

      repository.quit = true
      scheduler.step(now + 10.milliseconds)

      scheduler.quit_requested?.should be_false
    end
  end

  describe "#retry_openvr?" do
    it "間隔が空くたびに 1 回だけ真を返す" do
      scheduler, _ = build
      now = Time.instant

      scheduler.retry_openvr?(now).should be_false
      later = now + Runtime::Scheduler::OPENVR_RETRY_INTERVAL + 1.second
      scheduler.retry_openvr?(later).should be_true
      scheduler.retry_openvr?(later).should be_false
    end
  end

  describe "#retry_record?" do
    it "間隔が空くたびに 1 回だけ真を返す" do
      scheduler, _ = build
      now = Time.instant

      scheduler.retry_record?(now).should be_false
      later = now + Runtime::Scheduler::RECORD_RETRY_INTERVAL + 1.second
      scheduler.retry_record?(later).should be_true
      scheduler.retry_record?(later).should be_false
    end
  end

  describe "#poll_height?" do
    it "起動した直後に 1 回、その後は間隔が空くたびに 1 回だけ真を返す" do
      scheduler, _ = build
      now = Time.instant + 1.second

      scheduler.poll_height?(now).should be_true
      scheduler.poll_height?(now + 10.milliseconds).should be_false
      scheduler.poll_height?(now + Runtime::Scheduler::HEIGHT_POLL_INTERVAL).should be_true
    end
  end

  describe "#check_update?" do
    it "間隔が空くたびに 1 回だけ真を返す" do
      scheduler, _ = build
      now = Time.instant

      scheduler.check_update?(now).should be_false
      later = now + Runtime::Scheduler::UPDATE_CHECK_INTERVAL + 1.second
      scheduler.check_update?(later).should be_true
      scheduler.check_update?(later).should be_false
    end
  end
end
