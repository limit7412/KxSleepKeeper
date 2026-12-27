require "../spec_helper"

describe Config::FileRepository do
  describe "#save" do
    it "書き出した設定を読み戻せる" do
      directory = File.tempname("kxsleepkeeper-spec")
      path = File.join(directory, "config.json")
      repository = Config::FileRepository.new(path)

      repository.exists?.should be_false
      root = Config::Root.default
      root.log_level = "debug"
      repository.save(root)

      repository.exists?.should be_true
      repository.load.log_level.should eq "debug"
    ensure
      FileUtils.rm_rf(directory) if directory
    end

    # 一時ファイルへ書いてから置き換える。置き換えた後に残っていてはならない。
    it "一時ファイルを残さない" do
      directory = File.tempname("kxsleepkeeper-spec")
      path = File.join(directory, "config.json")

      Config::FileRepository.new(path).save(Config::Root.default)

      Dir.children(directory).should eq ["config.json"]
    ensure
      FileUtils.rm_rf(directory) if directory
    end
  end

  describe "#modified_at" do
    it "ファイルが無ければ nil を返す" do
      Config::FileRepository.new(File.tempname("kxsleepkeeper-spec")).modified_at.should be_nil
    end
  end
end
