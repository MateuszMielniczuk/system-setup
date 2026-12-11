#!/bin/bash

install_base() {
  local distro="$1"

  echo "Installing base packages on ${distro}..."

  # System-specific installations
  case "$distro" in
  opensuse-tumbleweed)
    install_suse
    ;;
  manjaro | cachyos | arch)
    install_arch
    ;;
  ubuntu | debian)
    install_debian
    ;;
  *)
    echo "❌ Error:  environment installation for '${distro}' is not supported."
    return 1
    ;;
  esac

  echo "✓ Base setup completed successfully!"
}

install_suse() {
  echo "Nothing important to install for suse"
}

install_arch() {
  echo "installing base packages for arch-based systems..."
  # change default shell
  chsh --shell /bin/bash

  # appimage support
  sudo pacman -S --needed fuse

  # set ufw rules for kde connect
  sudo ufw allow 1714:1764/udp
  sudo ufw allow 1714:1764/tcp
  sudo ufw reload

  # install yay (built in a temp dir so the repo and working directory stay clean)
  if command -v yay >/dev/null; then
    echo "yay already installed, skipping."
  else
    sudo pacman -S --needed git base-devel
    (
      yay_dir=$(mktemp -d) &&
        git clone https://aur.archlinux.org/yay.git "$yay_dir/yay" &&
        cd "$yay_dir/yay" &&
        makepkg -si
      status=$?
      rm -rf "$yay_dir"
      exit $status
    )
  fi

  # add udev rules for ledger: download, review, then run as root
  local ledger
  ledger=$(mktemp)
  if curl -fsSL -o "$ledger" https://raw.githubusercontent.com/ledgerhq/udev-rules/master/add_udev_rules.sh; then
    less "$ledger"
    read -p "Run the Ledger udev script above as root? (y/n): " ok
    [[ "$ok" =~ ^[Yy]$ ]] && sudo bash "$ledger"
  fi
  rm -f "$ledger"
}

install_debian() {
  echo "Nothing important to install for debian."
}
