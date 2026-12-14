function changes = printChanges(before, after)
%PRINTCHANGES  One line per package a lock change added (+), updated (~) or
%   removed (-). Returns all changes, as uvm.internal.lockChanges does.

    changes = uvm.internal.lockChanges(before, after);
    for c = changes(:)'
        name = uvm.internal.style('bold', c.name);
        switch c.change
            case 'added'
                uvm.internal.say(' + %s %s', name, c.to);
            case 'updated'
                uvm.internal.say(' ~ %s %s -> %s', name, c.from, c.to);
            case 'removed'
                uvm.internal.say(' - %s %s', name, c.from);
        end
    end
end
