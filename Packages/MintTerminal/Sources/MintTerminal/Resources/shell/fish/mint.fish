# Fish tells Mint about prompts and commands by itself; this only sends Mint's scripts along with
# ssh (see mint-ssh). A function of the user's own stays.
if set -q MINT_SSH; and not functions -q ssh
    function ssh --wraps ssh --description "ssh with Mint's shell integration"
        command /bin/sh $MINT_SSH $argv
    end
end
