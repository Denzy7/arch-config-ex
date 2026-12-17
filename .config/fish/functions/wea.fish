function wea --wraps='nmcli connection modify Wired\\ connection\\ 1 ipv4.method auto && nmcli connection down Wired\\ connection\\ 1 && nmcli connection up Wired\\ connection\\ 1' --description 'alias wea=nmcli connection modify Wired\\ connection\\ 1 ipv4.method auto && nmcli connection down Wired\\ connection\\ 1 && nmcli connection up Wired\\ connection\\ 1'
    nmcli connection modify Wired\ connection\ 1 ipv4.method auto && nmcli connection down Wired\ connection\ 1 && nmcli connection up Wired\ connection\ 1 $argv
end
