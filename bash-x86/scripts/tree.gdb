set pagination off
set breakpoint pending on
set print pretty on
set env LC_ALL C
break execute_command_internal
run -c 'ls -l | wc -l > out'
bt
info registers rdi rsi rdx rcx r8 rsp rip
p *command
p *command->value.Connection
p *command->value.Connection->first
p *command->value.Connection->first->value.Simple
p *command->value.Connection->first->value.Simple->words
p *command->value.Connection->first->value.Simple->words->word
p *command->value.Connection->first->value.Simple->words->next->word
p *command->value.Connection->second->value.Simple->redirects
p *command->value.Connection->second->value.Simple->redirects->redirectee.filename
x/6gx command
x/2gx command->value.Connection->first->value.Simple->words
x/8xb command->value.Connection->first->value.Simple->words->word->word
info proc mappings
kill
