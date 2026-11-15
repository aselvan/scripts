#!/usr/bin/env bash
################################################################################
#
# wifi_password.sh --- Read the wifi password from MacOS keychain
#
#
# Author:  Arul Selvan
# Created: Jul 28, 2023
#
################################################################################
# Version History:
#   July 28, 2023 --- Original version
#   Feb  20, 2025 --- Use standard includes, remove depricated airport command
#   Nov 15,  2026 --- Added remove the SSID and password from WiFi settings
# 
################################################################################

# version format YY.MM.DD
version=26.11.15
my_name="`basename $0`"
my_version="`basename $0` v$version"
my_title="Read the wifi password from MacOS keychain"
my_dirname=`dirname $0`
my_path=$(cd $my_dirname; pwd -P)
my_logfile="/tmp/$(echo $my_name|cut -d. -f1).log"
default_scripts_github=$HOME/src/scripts.github
scripts_github=${SCRIPTS_GITHUB:-$default_scripts_github}

# commandline options
options="s:i:lrvh?"
ssid=""
iface=""
remove=0
ventura_major_version=13

# ensure path for cron runs
export PATH="/bin:/usr/bin:/sbin:/usr/sbin:/usr/local/bin:$PATH"

usage() {
  cat << EOF
$my_name --- $my_title

Usage: $my_name [options]
  -s <ssid>  ---> Your wifi SSID whose password you need to read
  -i <iface> ---> Your WiFi interface
  -r         ---> Wipe your WiFi network and the password for the ssid passed.
  -l         ---> List all the wifi SSIDs saved in your WiFi preferences
  -v         ---> verbose mode prints info messages, otherwise just errors are printed
  -h         ---> print usage/help

example:
  $my_name -s MY_SSID
  
EOF
  exit 0
}

read_wifi_iface() {
  if [ ! -z "$iface" ] ; then
    return
  fi

  # need to find out the WiFi device first as they are not always en0
  iface=$(networksetup -listallhardwareports| awk '/Hardware Port: Wi-Fi/{getline; print $2}')
  if [ -z $iface ] ; then
    log.error "Not able to determine your WiFi interface, try running with -i <interface>"
    exit 2
  fi
}


remove_password() {
  read_wifi_iface
  check_root
  confirm_action "WARNING: Removing credentials & settings for SSID ($ssid) on device $iface"
  if [ $? -eq 0 ] ; then
    log.warn "skipping removal"
    exit 10
  fi
  log.stat "Removing password for network $ssid ..."
  #security delete-generic-password -l $ssid

  log.stat "Removing $ssid from WiFi settings on interface $iface ..."
  #networksetup -removepreferredwirelessnetwork $iface $ssid
  exit 0
}


list_ssids() {
  read_wifi_iface
  log.stat "List of SSIDs for your Wi-Fi interface: '$iface'"
  networksetup -listpreferredwirelessnetworks $iface
  exit 0
}

# -------------------------------  main -------------------------------
# First, make sure scripts root path is set, we need it to include files
if [ ! -z "$scripts_github" ] && [ -d $scripts_github ] ; then
  # include logger, functions etc as needed 
  source $scripts_github/utils/logger.sh
  source $scripts_github/utils/functions.sh
else
  echo "SCRIPTS_GITHUB env variable is either not set or has invalid path!"
  echo "The env variable should point to root dir of scripts i.e. $default_scripts_github"
  echo "See INSTALL instructions at: https://github.com/aselvan/scripts?tab=readme-ov-file#setup"
  exit 1
fi
# init logs
log.init $my_logfile

if [ "$os_name" != "Darwin" ] ; then
  log.error "error" "This script is for MacOS only!"
  exit 0
fi

# parse commandline options
while getopts $options opt ; do
  case $opt in
    s)
      ssid="$OPTARG"
      ;;
    i)
      iface="$OPTARG"
      ;;
    l)
      list_ssids
      ;;
    r)
      remove=1
      ;;
    v)
      verbose=1
      ;;
    ?|h|*)
      usage
      ;;
  esac
done

if [ -z $ssid ] ; then
  if [  $(macos_major_version) -gt $ventura_major_version ] ; then
    log.warn "Sorry, reading SSID is not supported on macOs $(macos_code_name). Use '-s <ssid>' option"
    usage
  fi
  
  log.stat "SSID not provided, attempting to determine currently connected SSID ..."
  ssid=`system_profiler SPAirPortDataType | awk '/Current Network Information/{getline; print $1; exit}'|tr -d ':'`
  if [ -z "$ssid" ] ; then
    log.error "Unable to read current SSID!"
    exit 1
  fi
  log.stat "Using SSID: '$ssid'..."
fi

# see if this call is to remove
if [ $remove -ne 0 ] ; then
  remove_password
fi

# this must be reading password call. Check if the version is less than ventura
if [  $(macos_major_version) -gt $ventura_major_version ] ; then
  log.warn "Sorry, reading passoword is depreciated on macOS $(macos_code_name), exiting..."
  exit 11
fi

log.stat "Enter your MacOS username and password when prompted ..."
password=$(security find-generic-password -ga $ssid -w 2>&1)
log.stat "SSID ($ssid) password: $password"

# copy password to paste buffer
echo $password|pbcopy
log.stat "Password is also copied to paste buffer for convenience [cmd+v to paste]"
