RSpec.describe Git::Pr::Release do
  include Git::Pr::Release::Util
  before do
    Timecop.freeze(Time.parse("2019-02-20 22:58:35"))

    @stubs = Faraday::Adapter::Test::Stubs.new
    @agent = Sawyer::Agent.new "http://foo.com/a/" do |conn|
      conn.builder.handlers.delete(Faraday::Adapter::NetHttp)
      conn.adapter :test, @stubs
    end
    @release_pr = Sawyer::Resource.new(@agent, load_yaml("pr_1.yml"))
    @merged_prs = [
      Sawyer::Resource.new(@agent, load_yaml("pr_3.yml")),
      Sawyer::Resource.new(@agent, load_yaml("pr_6.yml")),
    ]
    @changed_files = [
      Sawyer::Resource.new(@agent, load_yaml("pr_1_files.yml")),
    ]
  end

  describe "#build_pr_title_and_body" do
    context "without template_path" do
      it {
        pr_title, new_body = build_pr_title_and_body(@release_pr, @merged_prs, @changed_files, nil)
        expect(pr_title).to eq "Release 2019-02-20 22:58:35 +0900"
        expect(new_body).to eq <<~MARKDOWN
          - [ ] #3 @hakobe
          - [ ] #6 @ninjinkun
        MARKDOWN
      }
    end

    context "with template_path" do
      it {
        pr_title, new_body = build_pr_title_and_body(@release_pr, @merged_prs, @changed_files, "spec/fixtures/file/template_1.erb")
        expect(pr_title).to eq "a"
        expect(new_body).to eq <<~MARKDOWN
          b
        MARKDOWN
      }
    end
  end

  describe "#dump_result_as_json" do
    it {
      output = capture(:stdout) { dump_result_as_json(@release_pr, @merged_prs, @changed_files) }
      parsed_output = JSON.parse(output)

      expect(parsed_output.keys).to eq %w[release_pull_request merged_pull_requests changed_files]
      expect(parsed_output["release_pull_request"]).to eq({ "data" => JSON.parse(@release_pr.to_hash.to_json) })
      expect(parsed_output["merged_pull_requests"]).to eq @merged_prs.map {|e| JSON.parse(Git::Pr::Release::PullRequest.new(e).to_hash.to_json) }
      expect(parsed_output["changed_files"]).to eq @changed_files.map {|e| JSON.parse(e.to_hash.to_json) }
    }
  end

  describe "#merge_pr_body" do
    context "new pr added" do
      it {
        actual = merge_pr_body(<<~OLD_BODY, <<~NEW_BODY)
          - [x] #3 Provides a creating release pull-request object for template @hakobe
          - [ ] #6 Support two factor auth @ninjinkun
        OLD_BODY
          - [ ] #3 Provides a creating release pull-request object for template @hakobe
          - [ ] #4 use user who create PR if there is no assignee @hakobe
          - [ ] #6 Support two factor auth @ninjinkun
        NEW_BODY

        expect(actual).to eq <<~MARKDOWN.chomp
          - [x] #3 Provides a creating release pull-request object for template @hakobe
          - [ ] #4 use user who create PR if there is no assignee @hakobe
          - [ ] #6 Support two factor auth @ninjinkun
        MARKDOWN
      }
    end
    context "new pr added and keeping task status" do
      it {
        actual = merge_pr_body(<<~OLD_BODY, <<~NEW_BODY)
          - [x] #4 use user who create PR if there is no assignee @hakobe
          - [x] #6 Support two factor auth @ninjinkun
        OLD_BODY
          - [ ] #3 Provides a creating release pull-request object for template @hakobe
          - [ ] #4 use user who create PR if there is no assignee @hakobe
          - [ ] #6 Support two factor auth @ninjinkun
        NEW_BODY

        expect(actual).to eq <<~MARKDOWN.chomp
          - [ ] #3 Provides a creating release pull-request object for template @hakobe
          - [x] #4 use user who create PR if there is no assignee @hakobe
          - [x] #6 Support two factor auth @ninjinkun
        MARKDOWN
      }
    end
    context "new pr added when the same numbers are included in a forward match" do
      it {
        actual = merge_pr_body(<<~OLD_BODY, <<~NEW_BODY)
          - [x] #3 Provides a creating release pull-request object for template @hakobe
          - [ ] #6 Support two factor auth @ninjinkun
        OLD_BODY
          - [ ] #3 Provides a creating release pull-request object for template @hakobe
          - [ ] #4 use user who create PR if there is no assignee @hakobe
          - [ ] #6 Support two factor auth @ninjinkun
          - [ ] #30 Extract logic from bin/git-pr-release @banyan
        NEW_BODY

        expect(actual).to eq <<~MARKDOWN.chomp
          - [x] #3 Provides a creating release pull-request object for template @hakobe
          - [ ] #4 use user who create PR if there is no assignee @hakobe
          - [ ] #6 Support two factor auth @ninjinkun
          - [ ] #30 Extract logic from bin/git-pr-release @banyan
        MARKDOWN
      }
    end
    context "new pr added right before a pr whose line has changed" do
      it {
        actual = merge_pr_body(<<~OLD_BODY, <<~NEW_BODY)
          - [ ] #1 @alice
          - [x] #3 @bob
        OLD_BODY
          - [ ] #1 @alice
          - [ ] #2 @dave
          - [ ] #3 @carol
        NEW_BODY

        expect(actual).to eq <<~MARKDOWN.chomp
          - [ ] #1 @alice
          - [ ] #2 @dave
          - [x] #3 @carol
        MARKDOWN
      }
    end
    context "pr whose line has changed" do
      it {
        actual = merge_pr_body(<<~OLD_BODY, <<~NEW_BODY)
          - [x] #1 @alice
          - [ ] #3 @bob
        OLD_BODY
          - [ ] #1 @carol
          - [ ] #3 @bob
        NEW_BODY

        expect(actual).to eq <<~MARKDOWN.chomp
          - [x] #1 @carol
          - [ ] #3 @bob
        MARKDOWN
      }
    end
    context "pr removed and another pr added at its position" do
      it {
        actual = merge_pr_body(<<~OLD_BODY, <<~NEW_BODY)
          - [ ] #1 @alice
          - [x] #3 @bob
        OLD_BODY
          - [ ] #1 @alice
          - [ ] #4 @dave
        NEW_BODY

        expect(actual).to eq <<~MARKDOWN.chomp
          - [ ] #1 @alice
          - [x] #3 @bob
          - [ ] #4 @dave
        MARKDOWN
      }
    end
    context "checked items other than PRs" do
      let(:old_body) { <<~OLD_BODY }
        - [x] #3 Provides a creating release pull-request object for template @hakobe

        * [x] Announce the release
        * [ ] Deploy to staging
            * [x] Wait for the build
      OLD_BODY
      let(:new_body) { <<~NEW_BODY }
        - [ ] #3 Provides a creating release pull-request object for template @hakobe

        * [ ] Announce the release
        * [ ] Deploy to staging
            * [ ] Wait for the build
      NEW_BODY

      it "keeps only the checked line" do
        expect(merge_pr_body(old_body, new_body)).to eq <<~MARKDOWN.chomp
          - [x] #3 Provides a creating release pull-request object for template @hakobe

          * [x] Announce the release
          * [ ] Deploy to staging
              * [x] Wait for the build
        MARKDOWN
      end

      it "keeps checks when an item is added before checked items" do
        actual = merge_pr_body(<<~OLD, <<~NEW)
          * [x] Announce the release
          * [x] Deploy to staging
        OLD
          * [ ] Check the labels
          * [ ] Announce the release
          * [ ] Deploy to staging
        NEW

        expect(actual).to eq <<~MARKDOWN.chomp
          * [ ] Check the labels
          * [x] Announce the release
          * [x] Deploy to staging
        MARKDOWN
      end
    end
  end

  describe "#host_and_repository_and_scheme" do
    it {
      expect(self).to receive(:git).with(:config, "remote.origin.url") { ["https://github.com/motemen/git-pr-release\n"] }
      expect(host_and_repository_and_scheme).to eq [nil, "motemen/git-pr-release", "https"]
    }
    it {
      expect(self).to receive(:git).with(:config, "remote.origin.url") { ["ssh://git@github.com/motemen/git-pr-release.git\n"] }
      expect(host_and_repository_and_scheme).to eq [nil, "motemen/git-pr-release", "https"]
    }
    it {
      expect(self).to receive(:git).with(:config, "remote.origin.url") { ["http://ghe.example.com/motemen/git-pr-release\n"] }
      expect(host_and_repository_and_scheme).to eq ["ghe.example.com", "motemen/git-pr-release", "http"]
    }
    it {
      expect(self).to receive(:git).with(:config, "remote.origin.url") { ["ssh://git@ghe.example.com/motemen/git-pr-release.git\n"] }
      expect(host_and_repository_and_scheme).to eq ["ghe.example.com", "motemen/git-pr-release", "https"]
    }
  end
end
