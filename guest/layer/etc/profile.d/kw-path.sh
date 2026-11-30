_kw_sh=1
case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) PATH=$HOME/.local/bin:$PATH ;; esac
case ":$PATH:" in *":/run/kw/bin:"*) ;; *) PATH=/run/kw/bin:$PATH ;; esac
case ":$PATH:" in *":/usr/sbin:"*) ;; *) PATH=$PATH:/usr/local/sbin:/usr/sbin:/sbin ;; esac
case ":$PATH:" in *":/usr/lib/kw/bin:"*) ;; *) PATH=$PATH:/usr/lib/kw/bin ;; esac
case ":$PATH:" in *":/run/kw-lower/bin:"*) ;; *) PATH=$PATH:/run/kw-lower/bin ;; esac
export PATH
