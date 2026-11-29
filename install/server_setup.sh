# Debian server setup. Run PART 1 as root, PART 2 as the new user.
# Each block below can be pasted into the terminal as one piece.
# Keep your first SSH session open until you confirm login works in a new one.
#
# WARN ======================================================================
# WARN  Order matters. Do NOT skip steps:
# WARN   1. Part 1 as root: create user, install updates, firewall
# WARN   2. From your LAPTOP: ssh-copy-id to the NEW user, test key login
# WARN   3. Only then: SSH hardening (it disables root and password login)
# WARN   4. Part 2 ONLY as the new user, never as root
# WARN ======================================================================

# ======================== PART 1: run as root ========================
# log in: ssh root@<server_ip>

apt update && apt upgrade -y && apt install -y sudo ufw fail2ban unattended-upgrades

read -p 'Provide your username: ' user_name
adduser $user_name && usermod -aG sudo $user_name

# WARN: STOP. Do this on your LOCAL machine before going on (not root, the NEW user):
# WARN:   ssh-keygen -t ed25519 -C "laptop"        (only if ~/.ssh has no key)
# WARN:   ssh-copy-id $user_name@<server_ip>       (asks the password set above)
# WARN: Then verify in a NEW terminal, it must log in with the key:
# WARN:   ssh -o PasswordAuthentication=no $user_name@<server_ip>
# WARN: Do not continue until this works.

# ======================== firewall ========================
# Docker published ports bypass ufw. Bind containers to 127.0.0.1
# (-p 127.0.0.1:8080:80) and expose them through nginx/caddy on 80/443.
# 22000 is syncthing sync (tcp+udp)
ufw default deny incoming && ufw default allow outgoing &&
  ufw limit 22/tcp && ufw allow 80,443/tcp && ufw allow 22000 && ufw enable

# ======================== SSH hardening ========================
# WARN: only do this after key login works for the new user (see above)
# WARN: file is named 00- on purpose. sshd uses the FIRST value it finds and
# WARN: reads files alphabetically, so provider files like 50-cloud-init.conf
# WARN: (PasswordAuthentication yes) would override a 99- file.
cat >/etc/ssh/sshd_config.d/00-hardening.conf <<EOF
PermitRootLogin no
AllowUsers $user_name
PasswordAuthentication no
KbdInteractiveAuthentication no
PubkeyAuthentication yes
AuthenticationMethods publickey
PermitEmptyPasswords no
MaxAuthTries 3
LoginGraceTime 30
MaxStartups 10:30:60
X11Forwarding no
AllowTcpForwarding local
ClientAliveInterval 300
ClientAliveCountMax 2
EOF

# sshd -t catches typos before you lock yourself out
sshd -t && systemctl restart ssh &&
  echo "SSH restarted. Test login in a NEW terminal before closing this session!"

# WARN: verify the settings are really in effect (sshd -T shows the merged config):
#   sshd -T | grep -Ei 'permitrootlogin|passwordauthentication|allowusers'
# expected: permitrootlogin no, passwordauthentication no, allowusers <user>
# then from the laptop: ssh root@<server_ip> must be refused

systemctl enable --now fail2ban && dpkg-reconfigure -plow unattended-upgrades

# Root password: set a strong one and store it in a password manager.
# It is only usable via the provider VNC console once SSH root login is off.

# ======================== PART 2: run as the new user ========================
# WARN: log in as the NEW user first: ssh $user_name@<server_ip>
# WARN: Everything below (github key, ~/.ssh/config, syncthing) is per-user.
# WARN: Run as root it lands in /root and syncthing runs as root. Check:
#   whoami    # must NOT print root
[ "$(id -u)" -eq 0 ] && echo "WARN: you are root. Stop and log in as the new user!"

# ======================== install docker and docker-compose
sudo apt-get install ca-certificates curl -y &&
  sudo install -m 0755 -d /etc/apt/keyrings &&
  sudo curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc &&
  sudo chmod a+r /etc/apt/keyrings/docker.asc

# Add the repository to Apt sources:
echo \
  "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/debian \
  $(. /etc/os-release && echo "$VERSION_CODENAME") stable" |
  sudo tee /etc/apt/sources.list.d/docker.list >/dev/null

# Add your user to the docker group - takes effect after re-login
sudo apt-get update &&
  sudo apt-get install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin -y &&
  sudo usermod -aG docker $USER

# ======================== end of docker and docker-compose installation

# github setup
sudo apt install git-all -y

read -p 'Provide github user email: ' github_email
git config --global user.email $github_email
read -p 'Provide github username: ' github_username
git config --global user.name $github_username

# dedicated key for github; set a passphrase when asked
ssh-keygen -t ed25519 -C "github" -f ~/.ssh/id_ed25519_github

mkdir -p ~/.ssh && cat >>~/.ssh/config <<EOF
Host github.com
  IdentityFile ~/.ssh/id_ed25519_github
  IdentitiesOnly yes
EOF
chmod 600 ~/.ssh/config

# add the public key to github as a read-only deploy key per repo:
#   cat ~/.ssh/id_ed25519_github.pub
# then test: ssh -T git@github.com

# ======================== syncthing
sudo apt-get update && sudo apt-get install -y syncthing &&
  sudo systemctl enable --now syncthing@$USER.service

# Keep the GUI on 127.0.0.1:8384 (default) and set a GUI password.
# Access it from your local machine via ssh tunnel:
#   ssh -L <port_local>:127.0.0.1:8384 $user_name@<server_ip>

# ======================== OPTIONAL: login status ========================
# Shows disk, memory, load, pending updates, reboot required and failed units
# on every interactive SSH login. Debian has no dynamic MOTD, so use profile.d.
# For services that need a restart after library updates: sudo apt install needrestart
sudo tee /etc/profile.d/server-status.sh >/dev/null <<'EOF'
case $- in *i*) ;; *) return ;; esac
[ -n "$SSH_CONNECTION" ] || return

echo "== $(hostname) | $(. /etc/os-release && echo "$PRETTY_NAME") | $(uname -r)"
echo "uptime : $(uptime -p) | load: $(cut -d' ' -f1-3 /proc/loadavg)"
echo "memory : $(free -h | awk '/Mem/{print $3" / "$2}') | swap: $(free -h | awk '/Swap/{print $3" / "$2}')"
echo "disk   :"; df -h -x tmpfs -x devtmpfs -x efivarfs --output=target,size,used,pcent | sed 's/^/  /'

n=$(apt list --upgradable 2>/dev/null | tail -n +2 | wc -l)
[ "$n" -gt 0 ] && echo "UPDATES: $n packages upgradable (sudo apt update && sudo apt upgrade)"

latest=$(ls /boot/vmlinuz-* 2>/dev/null | sed 's|/boot/vmlinuz-||' | sort -V | tail -1)
{ [ -f /var/run/reboot-required ] || [ -n "$latest" ] && [ "$latest" != "$(uname -r)" ]; } &&
  echo "REBOOT REQUIRED (kernel or libs updated)"

f=$(systemctl --failed --no-legend 2>/dev/null | wc -l)
[ "$f" -gt 0 ] && echo "FAILED UNITS: $f (systemctl --failed)"

command -v docker >/dev/null && docker ps -q 2>/dev/null | wc -l | sed 's/^/containers running: /'
echo
EOF

# ======================== server notes
# - Know how to reach the provider VNC/rescue console in case you lock yourself out.
# - Enable provider snapshots and set up offsite backups (restic/rclone to object storage).
# - Use a separate ssh key per client device so one can be revoked.
