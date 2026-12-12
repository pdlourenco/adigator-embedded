function out=adigatorUpdateStruct(default,in,addfields)
%ADIGATORUPDATESTRUCT   create structure based on default values for all fields
%               updated with structure with potentially fewer fields
%
%   Input:
%       default     base structure
%       in          input structure (only fields coincident with default
%                   are copied)
%       addfields   (optional) boolean to add new fields if the input
%                   structure has fields not present in the default one
%
%   Output:
%       out         base structure updated according to in structure
%
%	Dependencies:
%		none
%
%   Copyright Pedro Lourenço and GMV.
%   2022-09  PEDRO LOURENÇO (PADL) - palourenco@gmv.com
%
%   Changelog:
%       2025-10 PADL    Add option to add new fields if the input structure
%                       has fields that the default one does not
%       2026-06         Warn when a field assignment lossily coerces the
%                       class of the default value (PR #3).
%       2026-12         Renamed from updatestruct (#271): another toolbox's
%                       updatestruct shadowed it. Compare with isequaln, so
%                       a NaN that survives the cast does not warn (#271).

if nargin<3
    addfields = false;
end

out = default;

complete_fields = fieldnames(default); % list of root fields in default
input_fields = fieldnames(in); % list of root fields in input struct

% run through the input structure fields
for ii=1:length(input_fields)
    if isfield(out,input_fields{ii}) % field exists
        if isstruct(out.(input_fields{ii})) % if it is a struct check nested field
            out.(input_fields{ii}) = adigatorUpdateStruct(default.(input_fields{ii}),in.(input_fields{ii}),addfields);
        else % if it is a simple field, copy it using the same variable type
            cast_val = feval(class(out.(input_fields{ii})),in.(input_fields{ii}));
            % isequaln, not isequal: NaN ~= NaN, so isequal would report a
            % NaN merged into a double field as changed by a no-op cast.
            % A lossy cast still differs (NaN -> int32 gives 0) and warns.
            if ~isequaln(cast_val, in.(input_fields{ii}))
                warning('adigatorUpdateStruct:typeCoercion', ...
                    'Field ''%s'' value changed when coerced from %s to %s.', ...
                    input_fields{ii}, class(in.(input_fields{ii})), class(out.(input_fields{ii})));
            end
            out.(input_fields{ii}) = cast_val;
        end
    elseif addfields % add field to default structure if it does not exist
        out.(input_fields{ii}) = in.(input_fields{ii});
    end
end