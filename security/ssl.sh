#!/usr/bin/env bash
################################################################################
# ssl.sh --- Download and/or validate SSL certs of a server
#
# Validation is done by downloading all the certificates in the certificate 
# chain. Optionally, you print the expiration date, issuer etc. The script
# uses openssl binary so it is a requirement but both Linux & MacOS should
# have openssl.
#
# Author:  Arul Selvan
# Created: Aug 7, 2019
################################################################################
# Version History:
#   Aug 7,  2019 --- Orginal version (from ~/.bashrc) moved to standalone script
#   May 19, 2024 --- Added options, validate chain, list chain error check etc.
#   Dec 6,  2024 --- Added validation for CN/SAN.
#   Dec 12, 2024 --- Option to save the SSL cert to a file
#   Dec 26, 2024 --- Check for openSSL as opposed to LibreSSL, renamed to ssl.sh
#   Sep 17, 2025 --- Added view option
#   Dec 04, 2026 --- Fixed intermediate cert validation, added check for ECDSA P-256
################################################################################

# version format YY.MM.DD
version=26.12.04
my_name="`basename $0`"
my_version="`basename $0` v$version"
my_title="Download and validate SSL certs of a server"
my_dirname=`dirname $0`
my_logfile="/tmp/$(echo $my_name|cut -d. -f1).log"
default_scripts_github=$HOME/src/scripts.github
scripts_github=${SCRIPTS_GITHUB:-$default_scripts_github}

# commandline options
options="c:s:d:o:x:f:lvh?"

optional_checks=""
show_ssl_chain=0
chain_depth=5
server=""
pem_path_prefix="/tmp/$(echo $my_name|cut -d. -f1)"
openssl_version_30x=0
ls_opt="-1t"
first_cert_name=""
last_cert_name=""
ssl_cert_file=""
openssl_version_string="OpenSSL"
command_name=""
supported_commands="validate|extract|view|p256"


usage() {
  cat << EOF
$my_title

Usage: $my_name [options]
  -c <command> ---> command to run [see supported commands below].
  -s <server>  ---> webserver who's SSL cert needs to be validated or extracted.
  -x <file>    ---> extract the cert and save it to file. No validation performed.
  -f <file>    ---> view the already extracted file [used by view command].
  -d <number>  ---> chain depth [default: $chain_depth is sufficient for most cases].
  -o <flags>   ---> Any openssl x509 flags example "-enddate -issuer -subject -fingerprint"
  -l           ---> list ssl chain starting from root -> server cert
  -v           ---> enable verbose, otherwise just errors are printed
  -h           ---> print usage/help

Supported commands: $supported_commands  
  $my_name -c validate -s google.com -o "-enddate -issuer"
  $my_name -c extract google.com -x ~/Desktop/google.pem"
  $my_name -c p256 vulnerable.com  # warn if the website uses a deprecated ECDSA P-256 (Mar 15, 2027) 
  
EOF
  exit 0
}

# NOTE: need to reverse the certs for older openssl version. As per ChatGPT openssl version
# at or below 3.0.10 lists order of certs starting with server,intermediate,root which 
# doesn't work for openssl verify. Need to change sort order accordingly
check_openssl_version() {

  local openssl_version=`openssl version |awk  '{ print $2; }'`
  local openssl_name=`openssl version |awk  '{ print $1; }'`

  if [ $openssl_name != $openssl_version_string ] ; then
    log.error "  This script needs $openssl_version_string but found $openssl_name. Install $openssl_version_string and try again."
    exit 98
  fi

  if version_le "$openssl_version" "3.0.10" ; then
    log.warn "  Openssl version is old: v${openssl_version}"
    ls_opt="-1rt"
    openssl_version_30x=1
  fi
}

list_ssl_chain() {
  if [ $show_ssl_chain -eq 0 ] ; then
    return
  fi
  log.stat "  SSL cert chain list:"
  local n=0
  for f in `ls $ls_opt ${pem_path_prefix}_?.pem` ; do
    local result=`openssl x509 -in $f -noout -subject -issuer|tr '\n' ' ,'`
    log.stat "    $n: $result" $black
    ((++n))
  done
}

extract_intermediary_certs() {
  # make sure there aren't any old *.pem siting around from prev runs
  rm -f ${pem_path_prefix}*.pem
  
  openssl s_client -showcerts -verify $chain_depth -connect $server:443 < /dev/null 2>/dev/null | awk -v path="${pem_path_prefix}" '/BEGIN CERTIFICATE/,/END CERTIFICATE/{ if(/BEGIN CERTIFICATE/){n++}; out=path "_" n ".pem"; print >out}'
  status_list=( ${PIPESTATUS[*]} )
  if [ ${status_list[0]} -ne 0 ] ; then
    log.error "  Timeout connecting to server $server ... exiting"
    exit 1
  elif [ ${status_list[1]} -ne 0 ] ; then
    log.error "  Error reading certs from server $server ... exiting"
    exit 2
  fi
  first_cert_name="${pem_path_prefix}_1.pem"
}

extract_name() {
  # extract the name from pem and return
  local c=$1
  name=$(openssl x509 -in $c -noout -subject | sed -n 's/.*CN[[:space:]]*=[[:space:]]*\([^,/]*\).*/\1/p')
  echo $name
}

validate_ssl_chain() {
  local invalid_cert=0
  log.stat "Validating SSL cert chain for server: $server"

  extract_intermediary_certs

  # go through the certificate chain files and validate each intermediate cert
  for cert in `ls $ls_opt ${pem_path_prefix}_?.pem` ; do
    untrusted=()
    for other in ${pem_path_prefix}_?.pem ; do
      [ "$other" != "$cert" ] && untrusted+=(-untrusted "$other")
    done
    openssl verify "${untrusted[@]}" "$cert" >/dev/null 2>&1 
    if [ $? -ne 0 ] ; then
      log.warn "  The intermediary cert '$(extract_name $cert)' faild verification!"
      invalid_cert=1
    fi
    last_cert_name=$cert
  done
  
  if [ $invalid_cert -eq 0 ] ; then
    log.stat  "  All intermediate SSL certs are valid ($server)" $green
  else
    log.error "  WARNING: One or more intermediate certs are invalid ($server)"
  fi
}

check_p256() {
  local invalid_cert=0  
  log.stat "Checking use of deprecated ECDSA P-256 (Mar 15, 2027)"
  
  extract_intermediary_certs

  for cert in `ls $ls_opt ${pem_path_prefix}_?.pem` ; do
    openssl x509 -in $cert -noout -text | egrep -q 'prime256v1|secp256r1'
    if [ $? -eq 0 ] ; then
      log.warn "  The intermediary cert '$(extract_name $cert)' using deprecated ECDSA P-256"
      invalid_cert=1      
    fi
  done
  
  if [ $invalid_cert -eq 0 ] ; then
    log.stat  "  No intermediate cert found with deprecated ECDSA P-256 ($server)" $green
  else
    log.error "  WARNING: One or more intermediate cert found with deprecated ECDSA P-256 ($server)"
  fi

}


# validate Subject Alternative Name (SAN)
validate_san() {
  log.stat "Validatin CN (Common Name) for server: $server"

  local cert_info=$(openssl s_client -connect "${server}:443" -servername "${server}" </dev/null 2>/dev/null | openssl x509 -noout -subject -ext subjectAltName)
  local subject=$(echo "${cert_info}" | grep "subject=" | sed 's/^subject= //')
  local san=$(echo "${cert_info}" | grep -o "DNS:[^,]*" | sed 's/DNS://g')
  local match_found=false

  if [[ "${server}" == "$(echo ${subject} | grep -o 'CN=[^,]*' | sed 's/CN=//')" ]]; then
    match_found=true
  else
    for name in ${san}; do
      if [[ "${server}" == "${name}" || "${name}" == "*.${server#*.}" ]]; then
        match_found=true
        break
      fi
    done
  fi

  if [ "${match_found}" = true ]; then
    log.stat  "  The CN name ($subject) matches $server" $green
  else
    log.error "  WARNING: CN ($subject) failed to match $server"
  fi
}

validate_expiry() {
  openssl x509 -checkend 0 -noout -in $last_cert_name 2>&1 >> $my_logfile
  if [ $? -ne 0 ] ; then
    log.warn  "ERROR: certificate may be valid but it is expired! Browser will refuse to load."
    log.error "Expired on: `openssl x509 -enddate -noout -in $last_cert_name | cut -d= -f2`"
  fi
}

additional_options() {
  if [ -z "$optional_checks" ] ; then
    return
  fi

  # pick the right cert for the sever (not cert from intermediate chain)
  local cert_name=""
  if [ $openssl_version_30x -eq 1 ] ; then
    openssl x509 -in $last_cert_name $optional_checks -noout
  else
    openssl x509 -in $first_cert_name $optional_checks -noout
  fi
}

extract_ssl_cert() {
  log.stat "\tExtracting the cert to the file: $ssl_cert_file"
  echo | openssl s_client -connect ${server}:443 -showcerts 2>/dev/null >$ssl_cert_file
}

view_ssl_cert() {
  log.stat "\tCert file content: $ssl_cert_file"
  if [ -z "$optional_checks" ] ; then
    openssl x509 -in $ssl_cert_file -noout -text
  else
    openssl x509 -in $ssl_cert_file $optional_checks -noout 
  fi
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
check_installed "openssl"

# parse commandline options
while getopts $options opt ; do
  case $opt in
    c)
      command_name="$OPTARG"
      ;;
    s)
      server="$OPTARG"
      ;;
    d)
      chain_depth="$OPTARG"
      ;;
    o)
      optional_checks="$OPTARG"
      ;;
    l)
      show_ssl_chain=1
      ;;
    x|f)
      ssl_cert_file="$OPTARG"
      ;;
    v)
      verbose=1
      ;;
    ?|h|*)
      usage
      ;;
  esac
done

check_openssl_version

# check for any commands
if [ -z "$command_name" ] ; then
  log.error "Missing arguments, see usage below"
  usage
fi

if [ -z "$server" ] && [ $command_name != "view" ] ; then
  log.error "Server name is missing! See usage below"
  usage
fi

case $command_name in
  validate)
    validate_ssl_chain
    list_ssl_chain
    validate_san
    additional_options
    validate_expiry
    ;;
  p256)
    check_p256
    ;;
  extract)
    if [ -z $ssl_cert_file ] ; then
      log.error "Extract requires filename to extract, See usage below"
      usage
    fi
    extract_ssl_cert
    ;;
  view)
    if [ -z $ssl_cert_file ] ; then
      log.error "Extract requires filename to view, See usage below"
      usage
    fi
    view_ssl_cert
    ;;
  *)
    log.error "Invalid command: $command_name"
    log.stat  "Available commands: $supported_commands"
    exit 1
    ;;
esac

