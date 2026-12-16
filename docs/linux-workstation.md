# Running the lab on a Linux workstation

How to move the whole lab (repo, Terraform, kind clusters, Claude Code) from a Mac with Docker Desktop
to a Linux machine you reach over SSH. On Linux, Docker Engine runs on the host with no VM in between,
so kind clusters get the machine's real CPU and memory, and a cluster that's meant to stay up (prod)
doesn't stop when a laptop sleeps.

Written for **Ubuntu or Debian on x86_64**. On another distro the steps are the same, but swap in its
package manager. Versions match CI (`.github/workflows/ci.yml`) and the Mac. Steps are numbered
`move.N` so it's easy to say where you are.

Keep the machine's hostname and address out of this repo: use an alias in `~/.ssh/config` on the Mac.

## move.1: check the machine

```sh
. /etc/os-release; echo "$PRETTY_NAME"   # Ubuntu/Debian? Otherwise adapt the apt steps
uname -m                                 # x86_64 expected
docker version 2>/dev/null | head -3     # is Docker already installed? (Engine, not Desktop)
```

## move.2: Docker Engine

Skip this step if `docker version` already shows a recent Engine and `docker run --rm hello-world` works
without `sudo`. Otherwise, use Docker's own apt repository (Ubuntu shown; on Debian, replace `ubuntu`
with `debian` in both URLs):

```sh
sudo apt-get update
sudo apt-get install -y ca-certificates curl
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] \
https://download.docker.com/linux/ubuntu $(. /etc/os-release; echo "$VERSION_CODENAME") stable" |
  sudo tee /etc/apt/sources.list.d/docker.list >/dev/null
sudo apt-get update
sudo apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin

sudo usermod -aG docker "$USER"   # run docker without sudo; log out and back in for it to apply
```

After logging back in, run `docker run --rm hello-world`.

The `docker` group is root-equivalent on that machine. That's normal for a single-user workstation,
but worth knowing.

## move.3: kernel limits kind needs

Several kind clusters at once exhaust the default inotify limits, and pods then fail with "too many
open files". These are the values kind's known-issues page recommends:

```sh
printf 'fs.inotify.max_user_watches = 524288\nfs.inotify.max_user_instances = 512\n' |
  sudo tee /etc/sysctl.d/99-kind.conf
sudo sysctl --system | grep inotify
```

## move.4: pinned CLI tools

Each tool is downloaded and checked against its published checksum before being installed. A mismatch
stops the step (`sha256sum --check` fails), so nothing unverified gets installed.

```sh
sudo apt-get install -y git jq make unzip xz-utils pipx tmux
cd "$(mktemp -d)"

# kind v0.33.0
curl -fsSLO https://github.com/kubernetes-sigs/kind/releases/download/v0.33.0/kind-linux-amd64
curl -fsSL https://github.com/kubernetes-sigs/kind/releases/download/v0.33.0/kind-linux-amd64.sha256sum |
  sha256sum --check
sudo install -m 0755 kind-linux-amd64 /usr/local/bin/kind

# kubectl v1.37.4
curl -fsSLO https://dl.k8s.io/release/v1.37.4/bin/linux/amd64/kubectl
echo "$(curl -fsSL https://dl.k8s.io/release/v1.37.4/bin/linux/amd64/kubectl.sha256)  kubectl" |
  sha256sum --check
sudo install -m 0755 kubectl /usr/local/bin/kubectl

# helm v4.3.1 (CI's pin)
curl -fsSLO https://get.helm.sh/helm-v4.3.1-linux-amd64.tar.gz
curl -fsSL https://get.helm.sh/helm-v4.3.1-linux-amd64.tar.gz.sha256sum | sha256sum --check
tar -xzf helm-v4.3.1-linux-amd64.tar.gz
sudo install -m 0755 linux-amd64/helm /usr/local/bin/helm

# terraform 1.17.3
curl -fsSLO https://releases.hashicorp.com/terraform/1.17.3/terraform_1.17.3_linux_amd64.zip
curl -fsSL https://releases.hashicorp.com/terraform/1.17.3/terraform_1.17.3_SHA256SUMS |
  grep linux_amd64.zip | sha256sum --check
unzip -o terraform_1.17.3_linux_amd64.zip terraform
sudo install -m 0755 terraform /usr/local/bin/terraform

# shellcheck v0.12.0 (the release publishes no checksum file)
curl -fsSL https://github.com/koalaman/shellcheck/releases/download/v0.12.0/shellcheck-v0.12.0.linux.x86_64.tar.xz |
  tar -xJ
sudo install -m 0755 shellcheck-v0.12.0/shellcheck /usr/local/bin/shellcheck

# bats 1.14.0
curl -fsSL https://github.com/bats-core/bats-core/archive/refs/tags/v1.14.0.tar.gz | tar -xz
sudo bats-core-1.14.0/install.sh /usr/local

# yamllint and pre-commit, each in its own virtualenv
pipx install yamllint==1.38.0
pipx install pre-commit==4.7.0
pipx ensurepath   # then open a new shell
```

Then check every version at once:

```sh
kind version; kubectl version --client | head -1; helm version --short; terraform version | head -1
shellcheck --version | sed -n 2p; bats --version; yamllint --version; pre-commit --version; jq --version
```

## move.5: GitHub CLI and git identity

```sh
sudo mkdir -p -m 755 /etc/apt/keyrings
curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg |
  sudo tee /etc/apt/keyrings/githubcli-archive-keyring.gpg >/dev/null
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] \
https://cli.github.com/packages stable main" | sudo tee /etc/apt/sources.list.d/github-cli.list >/dev/null
sudo apt-get update && sudo apt-get install -y gh

gh auth login        # GitHub.com, SSH, generate a new key for this machine
gh auth setup-git
```

Use the same commit identity as on the Mac (on the Mac, `git config --global --get user.email` shows it;
GitHub's noreply address keeps your real one out of public history):

```sh
git config --global user.name  "<same as the Mac>"
git config --global user.email "<same as the Mac>"
git config --global init.defaultBranch main
```

## move.6: the repo, and proof the toolchain works

```sh
mkdir -p ~/code && cd ~/code
gh repo clone imageek/agentic-devops-lab
cd agentic-devops-lab
pre-commit install
pre-commit run --all-files
make -C projects/03-monitoring-gitops-adoption lint test
```

If `make test` passes, every tool above works, Terraform included: it runs `terraform validate` with the
committed Linux provider hashes.

## move.7: Claude Code

```sh
curl -fsSL https://claude.ai/install.sh | bash
claude --version
```

Run it inside `tmux`, so it keeps working when the SSH connection drops or the Mac sleeps:

```sh
tmux new -s lab            # later: ssh in, then `tmux attach -t lab`
cd ~/code/agentic-devops-lab && claude    # log in on first run
```

The repo's `CLAUDE.md` and `.claude/skills/` come with the clone. Your personal Claude Code setup and its
memory don't, because they live in `~/.claude` on the Mac. See the next step.

## move.8: carry Claude Code's memory and settings across

What lives where on the Mac:

| Path | What | Move it? |
|---|---|---|
| `~/.claude/CLAUDE.md` | your global instructions | yes |
| `~/.claude/settings.json` | permissions, auto-mode rules, hooks | yes, minus Mac-only hooks |
| `~/.claude/skills/` | personal skills | yes |
| `~/.claude/projects/<project>/memory/` | what Claude remembers about this repo | **yes, renamed** |
| `~/.claude/projects/<project>/*.jsonl` | past conversation transcripts | no: tied to the Mac's paths |
| login credentials | stored in the macOS Keychain | no: log in again on the box |

**The memory folder is named after the repo's absolute path**, with `/` replaced by `-`. The Mac's is
`-Users-<you>-code-agentic-devops-lab`; on Linux, with the repo in `~/code`, it becomes
`-home-<you>-code-agentic-devops-lab`. After running `claude` once in the repo on the box (move.7),
check the exact name:

```sh
ls ~/.claude/projects/
```

Then, from the **Mac** (`box` is your `~/.ssh/config` alias; fill in both folder names):

```sh
scp -r ~/.claude/projects/-Users-<you>-code-agentic-devops-lab/memory \
  box:.claude/projects/-home-<you>-code-agentic-devops-lab/
scp ~/.claude/CLAUDE.md box:.claude/CLAUDE.md
scp -r ~/.claude/skills box:.claude/
```

Settings: if they contain hooks that call Mac-only programs, every hook event fails on Linux, so copy
them without the hooks (`jq` keeps everything else, permissions included):

```sh
jq 'del(.hooks)' ~/.claude/settings.json | ssh box 'cat > ~/.claude/settings.json'
```

`scp` and `ssh` follow symlinks, so files that are links into a dotfiles repo arrive as plain copies.
On the box, check it worked: start `claude` in the repo and ask what it remembers about project 03.

A few memories describe the Mac (shell aliases, `noclobber`, Docker Desktop limits). Tell Claude on the
box which ones no longer apply, and it will update them.

## move.9: staging on the box

The same commands as on the Mac:

```sh
cd ~/code/agentic-devops-lab/projects/03-monitoring-gitops-adoption
make up GITOPS_REVISION=main     # terraform apply (type yes), then waits
make grafana-secret CONTEXT=kind-mon-staging   # in another tmux pane, while it waits
make smoke
```

Then, on the Mac, free its resources: `make down` there destroys the Mac's `kind-mon-staging`
(Terraform asks first).

## Reaching the clusters from the Mac

- **Simplest:** do everything on the box, and port-forward through SSH, e.g.
  `ssh -L 3000:localhost:3000 box` plus `kubectl port-forward ... 3000:80` on the box, then open
  `http://localhost:3000` on the Mac.
- **kubectl on the Mac:** kind binds API servers to `127.0.0.1` by default. Milestone 4b binds prod's to
  the box's LAN address instead (`networking.api_server_address`), with the address in an untracked
  `terraform.tfvars`, so it never reaches the repo.
