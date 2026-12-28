require "../error/usecase"
require "../steamvr/usecase"

module Runtime
  # 終了イベントの確認と再試行を、決まった間隔で回す。
  # ロジックは持たず、usecase を呼ぶ順序と間隔だけを決める。
  class Scheduler
    # SteamVR より先に本体を手動起動した場合に備え、OpenVR の初期化を繰り返し試す間隔。
    OPENVR_RETRY_INTERVAL = 60.seconds
    # SteamVR の終了イベントを確認する間隔。
    QUIT_POLL_INTERVAL = 1.second
    # 更新を確認する間隔。起動時の 1 回目は composition root が行う。
    UPDATE_CHECK_INTERVAL = 24.hours
    # 設定へ書けなかった記録を書き直す間隔。
    RECORD_RETRY_INTERVAL = 60.seconds

    # HMD の位置と基準位置を読む間隔。
    #
    # ロスト前の基準位置は、直近 3 秒のうち 1 秒より前のものから選ぶ。この間隔なら 20 点ほどが入る。
    HEIGHT_POLL_INTERVAL = 100.milliseconds

    getter? quit_requested : Bool = false

    def initialize(@steamvr : SteamVR::Usecase, @errors : Error::Usecase)
      @next_retry = Time.instant + OPENVR_RETRY_INTERVAL
      @next_quit_poll = Time.instant
      @next_update_check = Time.instant + UPDATE_CHECK_INTERVAL
      @next_record_retry = Time.instant + RECORD_RETRY_INTERVAL
      @next_height_poll = Time.instant
    end

    # 主ループから繰り返し呼ぶ 1 拍。
    def step(now : Time::Instant = Time.instant) : Nil
      poll_steamvr(now)
    end

    private def poll_steamvr(now : Time::Instant) : Nil
      return if now < @next_quit_poll
      @next_quit_poll = now + QUIT_POLL_INTERVAL

      @errors.guard("error.steamvr_poll") do
        @quit_requested = true if @steamvr.quit_requested?
      end
    end

    # OpenVR の初期化をやり直すべき時刻になったかを返す。
    # 再試行そのものは composition root が行う。
    def retry_openvr?(now : Time::Instant = Time.instant) : Bool
      return false if now < @next_retry
      @next_retry = now + OPENVR_RETRY_INTERVAL
      true
    end

    # 更新を確認すべき時刻になったかを返す。
    # 確認そのものは composition root が行う。
    def check_update?(now : Time::Instant = Time.instant) : Bool
      return false if now < @next_update_check
      @next_update_check = now + UPDATE_CHECK_INTERVAL
      true
    end

    # 設定へ書けなかった記録を書き直すべき時刻になったかを返す。
    # 書き直しそのものは composition root が行う。
    def retry_record?(now : Time::Instant = Time.instant) : Bool
      return false if now < @next_record_retry
      @next_record_retry = now + RECORD_RETRY_INTERVAL
      true
    end

    # HMD の位置を読むべき時刻になったかを返す。
    # 読むことそのものは composition root が行う。
    def poll_height?(now : Time::Instant = Time.instant) : Bool
      return false if now < @next_height_poll
      @next_height_poll = now + HEIGHT_POLL_INTERVAL
      true
    end
  end
end
